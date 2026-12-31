import AuthenticationServices
import UIKit
import WebKit
import WidgetKit
import Combine

/// Owns the web view that shows the site and handles what a bare WKWebView
/// doesn't: alert/confirm dialogs, links that belong in Safari, file
/// downloads, and the page's messages to the app.
@MainActor
final class SiteController: NSObject, ObservableObject {
    let webView: WKWebView
    private weak var refresher: UpgradeRefresher?
    private var statusSub: AnyCancellable?
    private var downloadDestinations: [ObjectIdentifier: URL] = [:]
    private var googleSession: ASWebAuthenticationSession?

    override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.applicationNameForUserAgent = Config.safariUserAgentSuffix
        config.allowsInlineMediaPlayback = true
        webView = WKWebView(frame: .zero, configuration: config)
        super.init()

        config.userContentController.add(WeakMessageHandler(self), name: "afssNative")
        // Tells the page this build can sign in with Google (see signInWithGoogle).
        // afssNativeWidget: this build has the widget (see sendWidgetKeyToApp).
        // afssNativeVideo: this build may save a video to Photos (see mmYearMake).
        config.userContentController.addUserScript(WKUserScript(
            source: "window.afssNativeGoogle = true; window.afssNativeWidget = true; window.afssNativeVideo = true;", injectionTime: .atDocumentStart, forMainFrameOnly: true))
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.isOpaque = false
        webView.backgroundColor = .systemBackground
        webView.scrollView.backgroundColor = .systemBackground
        // Let the page lay itself out under the notch and home indicator; it
        // pads itself with env(safe-area-inset-*).
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.load(URLRequest(url: Config.siteURL))
    }

    func attach(_ refresher: UpgradeRefresher) {
        guard self.refresher == nil else { return }
        self.refresher = refresher
        statusSub = refresher.$status
            .dropFirst()
            .sink { [weak self] status in self?.sendStatus(status) }
    }

    /// Passes the refresh status to the page's Admin → Upgrade data card.
    private func sendStatus(_ status: RefreshStatus) {
        guard let data = try? JSONSerialization.data(withJSONObject: status.json),
              let json = String(data: data, encoding: .utf8) else { return }
        webView.evaluateJavaScript("window.afssNativeStatus && window.afssNativeStatus(\(json)); 0")
    }

    fileprivate func handleMessage(_ body: Any) {
        guard let dict = body as? [String: Any], let action = dict["action"] as? String,
              let refresher else { return }
        switch action {
        case "refresh":
            Task { await refresher.refresh(trigger: .user) }
        case "uploadKey":
            if let key = dict["key"] as? String, !key.isEmpty { refresher.uploadKey = key }
        case "widgetKey":
            // Empty when the page signs out.
            if let key = dict["key"] as? String, key != (WidgetKey.load() ?? "") {
                WidgetKey.save(key)
                WidgetCenter.shared.reloadAllTimelines()
            }
        case "status":
            sendStatus(refresher.status)
        default:
            break
        }
    }

    /// Google refuses to run in a web view, so its page opens in the system
    /// sign-in sheet. google-signin-app.html ends it with a hardinflights://
    /// address, whose answer goes back to the page to finish.
    private func signInWithGoogle(_ url: URL) {
        guard googleSession == nil else { return }
        let session = ASWebAuthenticationSession(url: url, callbackURLScheme: Config.googleCallbackScheme) { [weak self] callback, _ in
            Task { @MainActor in self?.googleFinished(callback) }
        }
        session.presentationContextProvider = self
        googleSession = session
        if !session.start() { googleFinished(nil) }
    }

    private func googleFinished(_ callback: URL?) {
        googleSession = nil
        guard let callback,
              let query = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.percentEncodedQuery,
              var site = URLComponents(url: Config.siteURL, resolvingAgainstBaseURL: false) else {
            webView.evaluateJavaScript("window.afssGoogleReset && window.afssGoogleReset(); 0")
            return
        }
        site.percentEncodedQuery = "gsignin=1&" + query
        if let url = site.url { webView.load(URLRequest(url: url)) }
    }

    private func openOutside(_ url: URL) {
        UIApplication.shared.open(url)
    }

    private func showOfflinePage() {
        let html = """
        <html><head><meta name="viewport" content="width=device-width, initial-scale=1">
        <style>body{font:17px -apple-system,sans-serif;display:flex;flex-direction:column;align-items:center;
        justify-content:center;height:90vh;margin:0;color:#4a5568;text-align:center}
        @media (prefers-color-scheme:dark){body{background:#1b1b1d;color:#b4b4b8}}
        a{color:#3b82c4;margin-top:12px;font-weight:600;text-decoration:none}</style></head>
        <body><div>Can't reach the site.</div><a href="\(Config.siteURL.absoluteString)">Try again</a></body></html>
        """
        webView.loadHTMLString(html, baseURL: nil)
    }
}

// MARK: - Navigation

extension SiteController: WKNavigationDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url else { return decisionHandler(.cancel) }
        if action.shouldPerformDownload { return decisionHandler(.download) }

        let scheme = url.scheme?.lowercased() ?? ""

        // The page's "open in Safari" links (x-safari-https://…). Hand them to
        // Safari, falling back to the plain https link.
        if scheme.hasPrefix("x-safari-") {
            let plain = URL(string: String(url.absoluteString.dropFirst("x-safari-".count)))
            UIApplication.shared.open(url) { opened in
                if !opened, let plain { UIApplication.shared.open(plain) }
            }
            return decisionHandler(.cancel)
        }

        switch scheme {
        case "about", "blob", "data":
            decisionHandler(.allow)
        case "http", "https":
            // target="_blank" arrives with no target frame; createWebViewWith
            // below decides where it goes.
            guard let frame = action.targetFrame else { return decisionHandler(.allow) }
            if frame.isMainFrame, url.host?.lowercased() == Config.googleSignInHost {
                signInWithGoogle(url)
                return decisionHandler(.cancel)
            }
            if !frame.isMainFrame || Config.opensInApp(url) {
                decisionHandler(.allow)
            } else {
                openOutside(url)
                decisionHandler(.cancel)
            }
        default:
            // mailto:, tel:, sms: and the like.
            openOutside(url)
            decisionHandler(.cancel)
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping @MainActor @Sendable (WKNavigationResponsePolicy) -> Void) {
        decisionHandler(response.canShowMIMEType ? .allow : .download)
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let code = (error as NSError).code
        if code == NSURLErrorCancelled { return }
        // A failed load of the site itself leaves a blank screen; offer a retry.
        if webView.url == nil || webView.url?.host == Config.siteURL.host || code == NSURLErrorNotConnectedToInternet {
            showOfflinePage()
        }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        webView.reload()
    }
}

// MARK: - Google sign-in

extension SiteController: ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        Presenter.keyWindow ?? ASPresentationAnchor()
    }
}

// MARK: - Dialogs and new windows

extension SiteController: WKUIDelegate {
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url {
            if Config.opensInApp(url) { webView.load(action.request) } else { openOutside(url) }
        }
        return nil
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor @Sendable () -> Void) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler() })
        guard Presenter.present(alert) else { return completionHandler() }
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor @Sendable (Bool) -> Void) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in completionHandler(false) })
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(true) })
        guard Presenter.present(alert) else { return completionHandler(false) }
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String,
                 defaultText: String?, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping @MainActor @Sendable (String?) -> Void) {
        let alert = UIAlertController(title: nil, message: prompt, preferredStyle: .alert)
        alert.addTextField { $0.text = defaultText }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in completionHandler(nil) })
        alert.addAction(UIAlertAction(title: "OK", style: .default) { [weak alert] _ in
            completionHandler(alert?.textFields?.first?.text)
        })
        guard Presenter.present(alert) else { return completionHandler(nil) }
    }
}

// MARK: - Downloads (the page's CSV exports and videos)

extension SiteController: WKDownloadDelegate {
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                  suggestedFilename: String, completionHandler: @escaping @MainActor @Sendable (URL?) -> Void) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Downloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let name = suggestedFilename.isEmpty ? "download" : suggestedFilename
        let dest = dir.appendingPathComponent(name)
        try? FileManager.default.removeItem(at: dest)
        downloadDestinations[ObjectIdentifier(download)] = dest
        completionHandler(dest)
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let url = downloadDestinations.removeValue(forKey: ObjectIdentifier(download)) else { return }
        let share = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        share.popoverPresentationController?.sourceView = webView
        Presenter.present(share)
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        downloadDestinations.removeValue(forKey: ObjectIdentifier(download))
    }
}

// MARK: - Helpers

/// Breaks the retain cycle between WKUserContentController and the controller.
private final class WeakMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: SiteController?
    init(_ target: SiteController) { self.target = target }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        let body = message.body
        let target = self.target
        Task { @MainActor in target?.handleMessage(body) }
    }
}

@MainActor
enum Presenter {
    static var keyWindow: UIWindow? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let windows = scenes.flatMap(\.windows)
        return windows.first(where: \.isKeyWindow) ?? windows.first
    }

    @discardableResult
    static func present(_ vc: UIViewController) -> Bool {
        var top = keyWindow?.rootViewController
        while let next = top?.presentedViewController, !next.isBeingDismissed { top = next }
        guard let top else { return false }
        top.present(vc, animated: true)
        return true
    }
}
