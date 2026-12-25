import Foundation

/// A saved search and how many of its flights have space now.
struct SearchSummary: Codable, Hashable {
    let name: String
    /// nil when it couldn't be checked.
    let out: Int?
    /// nil for a one-way.
    let back: Int?
}

/// What the Worker's /widget-updates answers. The layout is what's shown; the rest
/// is for a plain list when there is no layout this build can read.
struct Updates: Codable {
    /// When the upgrade file was saved, or the time of the live search.
    let dataAt: Date
    let searches: [SearchSummary]
    let layout: WidgetLayout?

    enum CodingKeys: String, CodingKey { case dataAt, searches, layout }
}

extension Updates {
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        dataAt = try values.decode(Date.self, forKey: .dataAt)
        searches = try values.decode([SearchSummary].self, forKey: .searches)
        layout = try? values.decode(WidgetLayout.self, forKey: .layout)
    }
}

/// The last answer, the page on show, and when to ask the Worker again.
enum UpdatesStore {
    private static let url = URL(string: "https://seats-proxy.erikchardin.workers.dev/widget-updates?layout=1")!
    private static let defaults = UserDefaults.standard

    private struct Saved: Codable {
        var key: String
        var updates: Updates
        var nextFetch: Date
    }

    enum Result {
        case signedOut
        case failed(retry: Date)
        case loaded(Updates, next: Date)
    }

    /// The page of the layout on show.
    static var page: Int {
        get { defaults.integer(forKey: "page") }
        set { defaults.set(newValue, forKey: "page") }
    }

    /// Which part of that page.
    static var part: Int {
        get { defaults.integer(forKey: "part") }
        set { defaults.set(newValue, forKey: "part") }
    }

    /// A button was tapped: the redraw that follows stays where it went, and with
    /// `refresh` asks the Worker again.
    static func tapped(page: Int, part: Int, refresh: Bool) {
        self.page = page
        self.part = part
        defaults.set(true, forKey: "tapped")
        if refresh { defaults.set(true, forKey: "refresh") }
    }

    /// Asks the Worker once an hour, or when told to refresh. In between, as when a
    /// page is turned, answers from what it has.
    static func load(now: Date = Date()) async -> Result {
        let tapped = defaults.bool(forKey: "tapped"), refresh = defaults.bool(forKey: "refresh")
        defaults.removeObject(forKey: "tapped")
        defaults.removeObject(forKey: "refresh")
        guard let key = WidgetKey.load() else {
            defaults.removeObject(forKey: "saved")
            page = 0
            part = 0
            return .signedOut
        }
        var saved = defaults.data(forKey: "saved").flatMap { try? JSONDecoder().decode(Saved.self, from: $0) }
        if saved?.key != key { saved = nil }
        // One kept from a build before the layout: ask again.
        if let kept = saved, kept.updates.layout == nil { saved?.nextFetch = min(kept.nextFetch, now) }
        if let saved, saved.nextFetch > now, !refresh {
            return .loaded(saved.updates, next: saved.nextFetch)
        }

        do {
            guard let updates = try await fetch(key) else { return .signedOut }
            // The Worker checks on the hour; five minutes later it's done.
            let done: TimeInterval = 5 * 60
            let next = Date(timeIntervalSince1970: (floor((now.timeIntervalSince1970 - done) / 3600) + 1) * 3600 + done)
            store(Saved(key: key, updates: updates, nextFetch: next))
            if !tapped {
                page = 0
                part = 0
            }
            return .loaded(updates, next: next)
        } catch {
            let retry = now.addingTimeInterval(15 * 60)
            guard var saved else { return .failed(retry: retry) }
            saved.nextFetch = retry
            store(saved)
            return .loaded(saved.updates, next: retry)
        }
    }

    /// nil when the Worker no longer knows the key.
    private static func fetch(_ key: String) async throws -> Updates? {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 25)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 { return nil }
        guard status == 200 else { throw URLError(.badServerResponse) }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(Updates.self, from: data)
    }

    private static func store(_ saved: Saved) {
        defaults.set(try? JSONEncoder().encode(saved), forKey: "saved")
    }
}
