import UIKit
import WebKit
import BackgroundTasks

/// What the Admin → Upgrade data card shows about the app's refreshes.
struct RefreshStatus: Equatable {
    enum State: String { case idle, running, ok, signedOut, challenge, failed }
    var state: State
    var message: String
    var lastSuccess: Date?

    var json: [String: Any] {
        var d: [String: Any] = ["state": state.rawValue, "message": message]
        if let lastSuccess { d["lastSuccess"] = ISO8601DateFormatter().string(from: lastSuccess) }
        return d
    }
}

/// Pulls the four upgrade exports from seats.aero and saves them through the
/// Worker, as the Shortcut does, but from the app's own hidden web view.
///
/// Servers can't do this: Cloudflare refuses GitHub Actions and Workers before
/// the login is even looked at. A web view on the phone is a real browser on a
/// home or mobile connection, so it gets through, and it keeps its own
/// seats.aero login.
@MainActor
final class UpgradeRefresher: ObservableObject {
    enum Trigger {
        case user, foreground, background, retry

        /// What Admin → Upgrade data → Recent runs calls it (RUN_TRIGGERS in the
        /// Worker). A retry follows a sign-in, so a person asked for it.
        var logName: String {
            switch self {
            case .user, .retry: return "app-refresh"
            case .foreground: return "app-open"
            case .background: return "app-background"
            }
        }
    }

    static let shared = UpgradeRefresher()

    @Published private(set) var status: RefreshStatus
    @Published var showSignIn = false
    @Published var showSignedOutAlert = false

    /// Shares cookies with the site's web view (both use the default store),
    /// so signing in to seats.aero in either one covers both.
    let webView: WKWebView

    private var running = false
    private var retryAfterSignIn = false
    private var failureReport: Task<Void, Never>?
    private let defaults = UserDefaults.standard

    private enum Key {
        static let lastSuccess = "refresh.lastSuccess"
        static let lastAttempt = "refresh.lastAttempt"
        /// Set after the first successful refresh, so the app only refreshes on
        /// its own for someone who has signed in to seats.aero in it.
        static let autoEnabled = "refresh.autoEnabled"
        static let alertedSignedOut = "refresh.alertedSignedOut"
        static let uploadKey = "refresh.uploadKey"
    }

    /// What the Worker asks for before it saves upgrade data. The page sends it
    /// when the admin is signed in; kept here for refreshes with no page open.
    var uploadKey: String? {
        get { defaults.string(forKey: Key.uploadKey) }
        set { defaults.set(newValue, forKey: Key.uploadKey) }
    }

    private init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.applicationNameForUserAgent = Config.safariUserAgentSuffix
        webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 800), configuration: config)
        status = RefreshStatus(state: .idle, message: "",
                               lastSuccess: UserDefaults.standard.object(forKey: Key.lastSuccess) as? Date)
    }

    // MARK: - When to refresh

    /// Refreshes if this app has refreshed before and the data is over
    /// `Config.staleAfter` old, however it was last saved.
    func refreshIfStale(trigger: Trigger) async {
        guard defaults.bool(forKey: Key.autoEnabled), uploadKey != nil, !running else { return }
        if let lastAttempt = defaults.object(forKey: Key.lastAttempt) as? Date,
           Date().timeIntervalSince(lastAttempt) < Config.minRetryGap { return }
        let dataTime = await latestDataTime() ?? status.lastSuccess
        if let dataTime, Date().timeIntervalSince(dataTime) < Config.staleAfter { return }
        await refresh(trigger: trigger)
    }

    func backgroundRefresh() async {
        Self.scheduleBackgroundRefresh()
        await refreshIfStale(trigger: .background)
        // iOS suspends the app once this returns, so let a failure get out first.
        await failureReport?.value
    }

    nonisolated static func scheduleBackgroundRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: Config.refreshTaskID)
        request.earliestBeginDate = Date(timeIntervalSinceNow: Config.staleAfter)
        try? BGTaskScheduler.shared.submit(request)
    }

    // MARK: - The refresh

    func refresh(trigger: Trigger) async {
        guard !running else { return }
        guard uploadKey != nil else {
            return fail("Sign in to the app as the admin, then try again.")
        }
        running = true
        defer { running = false }
        defaults.set(Date(), forKey: Key.lastAttempt)

        setRunning("Opening the data site…")
        park()
        let deadline = Date().addingTimeInterval(trigger == .background ? 25 : 45)
        switch await openSeatsPage(until: deadline) {
        case .challenge:
            return needsUser(.challenge, "The data site wants a security check.", trigger)
        case .timedOut:
            return fail("The data site didn't load in time.", trigger)
        case .ready:
            break
        }

        setRunning("Pulling PZ, PN, RN and IN…")
        let result: [String: Any]
        do {
            let raw = try await webView.callAsyncJavaScript(ExportScript.source, arguments: [:],
                                                             in: nil, contentWorld: .defaultClient)
            result = raw as? [String: Any] ?? [:]
        } catch {
            return fail("The export script failed: \(error.localizedDescription)", trigger)
        }
        let detail = result["error"] as? String
        if result["signedOut"] as? Bool == true {
            return needsUser(.signedOut, "Signed out of the data site.", trigger, detail: detail)
        }
        if result["challenge"] as? Bool == true {
            return needsUser(.challenge, "The data site wants a security check.", trigger, detail: detail)
        }
        guard result["ok"] as? Bool == true, let csv = result["csv"] as? String else {
            return fail(result["error"] as? String ?? "Nothing came back from the data site.", trigger)
        }
        let summary = result["summary"] as? String ?? ""

        setRunning("Saving \(summary)…")
        do {
            try await upload(csv, trigger)
        } catch {
            return fail("Pulled \(summary), but saving failed: \(error.localizedDescription)", trigger)
        }

        let now = Date()
        defaults.set(now, forKey: Key.lastSuccess)
        defaults.set(true, forKey: Key.autoEnabled)
        defaults.set(false, forKey: Key.alertedSignedOut)
        status = RefreshStatus(state: .ok, message: "Saved \(summary).", lastSuccess: now)
        webView.load(URLRequest(url: URL(string: "about:blank")!))
    }

    /// Called when the sign-in sheet closes: put the web view back out of
    /// sight and try again.
    func signInDismissed() {
        park()
        guard retryAfterSignIn else { return }
        retryAfterSignIn = false
        Task { await refresh(trigger: .retry) }
    }

    // MARK: - Steps

    private enum PageState: String { case loading, challenge, ready, elsewhere }

    /// Loads seats.aero and waits for a real page, letting a Cloudflare
    /// "Just a moment…" check finish on its own if it can.
    private func openSeatsPage(until deadline: Date) async -> PageOutcome {
        webView.load(URLRequest(url: Config.seatsPageURL))
        var last = PageState.loading
        while Date() < deadline {
            try? await Task.sleep(nanoseconds: 500_000_000)
            if Task.isCancelled { return .timedOut }
            if webView.isLoading { continue }
            last = await pageState()
            if last == .ready || last == .elsewhere { return .ready }
        }
        return last == .challenge ? .challenge : .timedOut
    }

    private enum PageOutcome { case ready, challenge, timedOut }

    private func pageState() async -> PageState {
        let js = #"""
        (function(){
          if (/just a moment|attention required|checking your browser/i.test(document.title || "")) return "challenge";
          if (document.readyState !== "complete") return "loading";
          return /(^|\.)seats\.aero$/.test(location.hostname) ? "ready" : "elsewhere";
        })()
        """#
        let raw = try? await webView.evaluateJavaScript(js) as? String
        return raw.flatMap(PageState.init(rawValue:)) ?? .loading
    }

    private func upload(_ csv: String, _ trigger: Trigger) async throws {
        var request = URLRequest(url: Config.updateCSVURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 120
        request.httpBody = try JSONSerialization.data(withJSONObject:
            ["content": csv, "key": uploadKey ?? "", "trigger": trigger.logName])
        let (data, response) = try await URLSession.shared.data(for: request)
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if json?["ok"] as? Bool == true { return }
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        let reason = json?["error"] as? String ?? String(decoding: data.prefix(200), as: UTF8.self)
        throw RefreshError("the Worker answered \(code) \(reason)")
    }

    private func latestDataTime() async -> Date? {
        var request = URLRequest(url: Config.latestDataCommitURL)
        request.timeoutInterval = 10
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        guard let fetched = try? await URLSession.shared.data(for: request) else { return nil }
        let data = fetched.0
        guard let list = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]],
              let commit = list.first?["commit"] as? [String: Any],
              let committer = commit["committer"] as? [String: Any],
              let date = committer["date"] as? String else { return nil }
        return ISO8601DateFormatter().date(from: date)
    }

    // MARK: - Status

    /// Signed out or stopped by Cloudflare: only a person can fix either.
    private func needsUser(_ state: RefreshStatus.State, _ message: String, _ trigger: Trigger,
                           detail: String? = nil) {
        reportFailure(message, trigger)
        // After a sign-in that didn't help, say what seats.aero actually answered.
        let text = trigger == .user || detail == nil ? message : message + " (" + detail! + ")"
        switch trigger {
        case .user:
            status = RefreshStatus(state: state, message: text + " Sign in, then tap Done.",
                                   lastSuccess: status.lastSuccess)
            retryAfterSignIn = true
            showSignIn = true
        case .foreground:
            status = RefreshStatus(state: state, message: text + " Tap Refresh now to sign in.",
                                   lastSuccess: status.lastSuccess)
            // Say so once per sign-out, not on every open.
            if state == .signedOut && !defaults.bool(forKey: Key.alertedSignedOut) {
                defaults.set(true, forKey: Key.alertedSignedOut)
                retryAfterSignIn = true
                showSignedOutAlert = true
            }
        case .background, .retry:
            status = RefreshStatus(state: state, message: text + " Tap Refresh now to sign in.",
                                   lastSuccess: status.lastSuccess)
        }
    }

    private func setRunning(_ message: String) {
        status = RefreshStatus(state: .running, message: message, lastSuccess: status.lastSuccess)
    }

    /// `trigger` is nil when the refresh never started, which isn't logged.
    private func fail(_ message: String, _ trigger: Trigger? = nil) {
        if let trigger { reportFailure(message, trigger) }
        status = RefreshStatus(state: .failed, message: message, lastSuccess: status.lastSuccess)
        webView.load(URLRequest(url: URL(string: "about:blank")!))
    }

    /// Logs a failed refresh with the Worker. Its own task, so it still goes out
    /// when iOS has cancelled the background one. Best effort.
    private func reportFailure(_ message: String, _ trigger: Trigger) {
        guard let uploadKey else { return }
        var request = URLRequest(url: Config.reportRunURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 10
        request.httpBody = try? JSONSerialization.data(withJSONObject:
            ["key": uploadKey, "trigger": trigger.logName, "error": message])
        failureReport = Task { [request] in _ = try? await URLSession.shared.data(for: request) }
    }

    /// Keeps the web view in the window, invisible and untouchable, so WebKit
    /// runs it at full speed rather than as a detached view.
    private func park() {
        guard !showSignIn, let window = Presenter.keyWindow else { return }
        if webView.superview !== window {
            webView.removeFromSuperview()
            webView.frame = window.bounds
            webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            window.insertSubview(webView, at: 0)
        }
        webView.alpha = 0.01
        webView.isUserInteractionEnabled = false
    }
}

struct RefreshError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}
