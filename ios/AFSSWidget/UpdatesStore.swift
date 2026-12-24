import Foundation

/// One flight that opened on a saved search. `kind` is "new"; an answer kept from
/// an older version can also hold "gone", which isn't shown.
struct FlightChange: Codable, Hashable {
    let kind: String
    let at: Date
    let cls: String
    let date: String
    let flight: String
    let from: String
    let to: String
    let seats: Int
    /// The saved search it's from, and how many others also have it. nil in an
    /// answer kept from before these were sent.
    var search: String? = nil
    var also: Int? = nil
}

/// A saved search and how many of its flights have space now.
struct SearchSummary: Codable, Hashable {
    let name: String
    let detail: String
    /// nil when it couldn't be checked.
    let out: Int?
    /// nil for a one-way.
    let back: Int?
}

/// What the Worker's /widget-updates answers.
struct Updates: Codable {
    /// When the upgrade file was saved, or the time of the live search.
    let dataAt: Date
    let searches: [SearchSummary]
    let changes: [FlightChange]
}

/// The last answer, the page on show, and when to ask the Worker again.
enum UpdatesStore {
    static let rowsPerPage = 3
    private static let url = URL(string: "https://seats-proxy.erikchardin.workers.dev/widget-updates")!
    private static let window: TimeInterval = 24 * 60 * 60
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

    static var page: Int {
        get { defaults.integer(forKey: "page") }
        set { defaults.set(newValue, forKey: "page") }
    }

    /// Asks the Worker once an hour. In between, as when a page is turned,
    /// answers from what it has.
    static func load(now: Date = Date()) async -> Result {
        guard let key = WidgetKey.load() else {
            defaults.removeObject(forKey: "saved")
            page = 0
            return .signedOut
        }
        var saved = defaults.data(forKey: "saved").flatMap { try? JSONDecoder().decode(Saved.self, from: $0) }
        if saved?.key != key { saved = nil }
        if let saved, saved.nextFetch > now {
            return .loaded(recent(saved.updates, now), next: saved.nextFetch)
        }

        do {
            guard let updates = try await fetch(key) else { return .signedOut }
            // The Worker checks on the hour; a few minutes later it's done.
            let nextHour = (floor(now.timeIntervalSince1970 / 3600) + 1) * 3600
            let next = Date(timeIntervalSince1970: nextHour + 5 * 60)
            store(Saved(key: key, updates: updates, nextFetch: next))
            page = 0
            return .loaded(recent(updates, now), next: next)
        } catch {
            let retry = now.addingTimeInterval(15 * 60)
            guard var saved else { return .failed(retry: retry) }
            saved.nextFetch = retry
            store(saved)
            return .loaded(recent(saved.updates, now), next: retry)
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

    private static func recent(_ u: Updates, _ now: Date) -> Updates {
        Updates(dataAt: u.dataAt, searches: u.searches,
                changes: u.changes.filter { $0.kind == "new" && now.timeIntervalSince($0.at) <= window })
    }
}
