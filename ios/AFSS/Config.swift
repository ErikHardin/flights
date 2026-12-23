import UIKit

enum Config {
    /// The web app this shell shows.
    static let siteURL = URL(string: "https://ech-technicalsolutions.com/flights/")!

    /// Hosts that open inside the app. Everything else (United, Delta, Aeroplan
    /// booking links) goes to Safari. seats.aero is here for the OAuth consent
    /// page, which redirects back to the site.
    static let inAppHosts: Set<String> = [
        "ech-technicalsolutions.com",
        "www.ech-technicalsolutions.com",
        "seats.aero",
        "www.seats.aero",
    ]

    /// Google's sign-in page, opened in the system sign-in sheet, and the scheme
    /// google-signin-app.html uses to hand the answer back.
    static let googleSignInHost = "accounts.google.com"
    static let googleCallbackScheme = "hardinflights"

    /// The page the refresher opens before pulling the exports, so its requests
    /// are same-origin and carry the app's seats.aero login.
    static let seatsPageURL = URL(string: "https://seats.aero/pnpz")!

    /// Where the combined export is saved, the same endpoint the Shortcut and
    /// the manual import post to.
    static let updateCSVURL = URL(string: "https://seats-proxy.erikchardin.workers.dev/update-csv")!

    /// Where a refresh that saved nothing is reported, for Admin → Upgrade data →
    /// Recent runs. The Worker logs the ones that saved.
    static let reportRunURL = URL(string: "https://seats-proxy.erikchardin.workers.dev/update-run")!

    /// The last commit of the upgrade data, however it was made, to tell how
    /// old the data is.
    static let latestDataCommitURL = URL(string:
        "https://api.github.com/repos/ErikHardin/flights/commits?path=PNPZ_Data_PZ.csv&per_page=1")!

    /// Must match BGTaskSchedulerPermittedIdentifiers in AFSS-Info.plist.
    static let refreshTaskID = "com.ech-technicalsolutions.afss.upgrade-refresh"

    /// Refresh on open when the data is older than this.
    static let staleAfter: TimeInterval = 2 * 60 * 60
    /// Don't retry an automatic refresh sooner than this after the last attempt.
    static let minRetryGap: TimeInterval = 15 * 60

    /// Appended to WebKit's user agent so both web views read as Safari, which
    /// Cloudflare treats better than a bare WKWebView agent.
    @MainActor static var safariUserAgentSuffix: String {
        let parts = UIDevice.current.systemVersion.split(separator: ".").prefix(2)
        return "Version/\(parts.joined(separator: ".")) Mobile/15E148 Safari/604.1"
    }

    static func opensInApp(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        return inAppHosts.contains(host)
    }
}
