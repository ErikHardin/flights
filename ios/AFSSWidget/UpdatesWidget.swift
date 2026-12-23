import AppIntents
import SwiftUI
import WidgetKit

@main
struct AFSSWidgets: WidgetBundle {
    var body: some Widget { UpdatesWidget() }
}

/// Flights that opened or went on the user's alerted saved searches in the last
/// 24 hours, newest first, three to a page.
struct UpdatesWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "UpgradeUpdates", provider: UpdatesProvider()) { entry in
            UpdatesView(entry: entry)
                .containerBackground(Palette.surface, for: .widget)
        }
        .configurationDisplayName("Upgrade updates")
        .description("What opened and what went on your saved searches in the last 24 hours.")
        .supportedFamilies([.systemMedium])
        .contentMarginsDisabled()
    }
}

/// The ‹ and › buttons. The widget redraws by itself once this returns.
struct TurnPageIntent: AppIntent {
    static var title: LocalizedStringResource = "Turn page"
    static var isDiscoverable = false

    @Parameter(title: "Page") var page: Int

    init() {}
    init(page: Int) { self.page = page }

    func perform() async throws -> some IntentResult {
        UpdatesStore.page = page
        return .result()
    }
}

// MARK: - Timeline

struct UpdatesEntry: TimelineEntry {
    enum Content {
        case signedOut
        case failed
        case updates(Updates, page: Int)
    }
    let date: Date
    let content: Content
}

struct UpdatesProvider: TimelineProvider {
    func placeholder(in context: Context) -> UpdatesEntry { .sample }

    func getSnapshot(in context: Context, completion: @escaping (UpdatesEntry) -> Void) {
        if context.isPreview { return completion(.sample) }
        Task { completion(await entry().0) }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<UpdatesEntry>) -> Void) {
        Task {
            let (entry, next) = await entry()
            completion(Timeline(entries: [entry], policy: .after(next)))
        }
    }

    private func entry() async -> (UpdatesEntry, Date) {
        let now = Date()
        switch await UpdatesStore.load(now: now) {
        case .signedOut:
            // The app redraws the widget when someone signs in; this is the backstop.
            return (UpdatesEntry(date: now, content: .signedOut), now.addingTimeInterval(15 * 60))
        case .failed(let retry):
            return (UpdatesEntry(date: now, content: .failed), retry)
        case .loaded(let updates, let next):
            return (UpdatesEntry(date: now, content: .updates(updates, page: UpdatesStore.page)), next)
        }
    }
}

extension UpdatesEntry {
    /// Shown in the widget gallery.
    static var sample: UpdatesEntry {
        let now = Date()
        let changes = [
            FlightChange(kind: "new", at: now, cls: "PZ", date: "2027-03-03", flight: "UA901", from: "SFO", to: "LHR", seats: 2),
            FlightChange(kind: "gone", at: now.addingTimeInterval(-3600), cls: "PZ", date: "2027-04-14", flight: "UA79", from: "EWR", to: "NRT", seats: 0),
            FlightChange(kind: "new", at: now.addingTimeInterval(-3 * 3600), cls: "PN", date: "2027-01-09", flight: "UA46", from: "IAH", to: "FRA", seats: 4),
        ]
        return UpdatesEntry(date: now, content: .updates(
            Updates(checkedAt: now, dataAt: now, searches: 3, open: 11, changes: changes), page: 0))
    }
}

// MARK: - Views

struct UpdatesView: View {
    let entry: UpdatesEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Label("Upgrade updates", systemImage: "airplane")
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(Palette.blue)
                Spacer()
                if let headerTime {
                    Text(headerTime)
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.grey)
                }
            }
            .lineLimit(1)
            .frame(height: 16)
            .padding(.bottom, 4)

            switch entry.content {
            case .signedOut:
                message("Not signed in", "Open the app and sign in to see your updates.")
            case .failed:
                message("Couldn't load updates", "It will try again in a few minutes.")
            case .updates(let updates, _) where updates.searches == 0:
                message("No alerts on", "Tap the bell on a saved upgrade search in the app.")
            case .updates(let updates, _) where updates.changes.isEmpty:
                message("No changes in 24 hours",
                        "\(count(updates.searches, "search", "searches")) checked · \(count(updates.open, "flight has", "flights have")) space now")
            case .updates(let updates, let page):
                ChangesPage(changes: updates.changes, page: page, now: entry.date)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 11)
        .padding(.bottom, 7)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    /// When the upgrade data was last updated. With no flights to date it by,
    /// when it was last checked.
    private var headerTime: String? {
        guard case .updates(let updates, _) = entry.content, updates.searches > 0 else { return nil }
        if let dataAt = updates.dataAt { return "Data " + clock(dataAt, now: entry.date) }
        return "Checked " + clock(updates.checkedAt, now: entry.date)
    }

    private func message(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Palette.text)
            Text(detail).font(.system(size: 12)).foregroundStyle(Palette.grey)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func count(_ n: Int, _ one: String, _ many: String) -> String { "\(n) \(n == 1 ? one : many)" }
}

private struct ChangesPage: View {
    let changes: [FlightChange]
    let page: Int
    let now: Date

    private var pages: Int { (changes.count + UpdatesStore.rowsPerPage - 1) / UpdatesStore.rowsPerPage }
    private var shown: Int { min(max(page, 0), pages - 1) }

    var body: some View {
        let first = shown * UpdatesStore.rowsPerPage
        VStack(spacing: 0) {
            ForEach(0..<UpdatesStore.rowsPerPage, id: \.self) { i in
                Group {
                    if first + i < changes.count {
                        ChangeRow(change: changes[first + i], now: now)
                    } else {
                        Color.clear
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            HStack(spacing: 0) {
                Text(summary).font(.system(size: 11)).foregroundStyle(Palette.grey)
                Spacer()
                if pages > 1 {
                    turn("chevron.left", to: shown - 1, label: "Previous page")
                    Text("\(shown + 1) of \(pages)")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Palette.blue)
                    turn("chevron.right", to: shown + 1, label: "Next page")
                }
            }
            .lineLimit(1)
            .frame(height: 24)
        }
    }

    private var summary: String {
        let gone = changes.filter(\.isGone).count
        return "\(changes.count - gone) new, \(gone) gone in 24 hours"
    }

    private func turn(_ symbol: String, to target: Int, label: String) -> some View {
        let possible = target >= 0 && target < pages
        return Button(intent: TurnPageIntent(page: target)) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(possible ? Palette.blue : Palette.line)
                .frame(width: 38, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!possible)
        .accessibilityLabel(label)
    }
}

private struct ChangeRow: View {
    let change: FlightChange
    let now: Date

    var body: some View {
        HStack(spacing: 9) {
            Text(change.isGone ? "GONE" : "NEW")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(change.isGone ? Palette.red : Palette.green)
                .frame(width: 44, height: 18)
                .background(change.isGone ? Palette.redPale : Palette.greenPale, in: RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 0) {
                main("\(change.from) → \(change.to)")
                detail("\(change.flight) · \(day)")
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 0) {
                main(change.isGone ? change.cls : "\(change.cls) \(change.seats)")
                detail(clock(change.at, now: now))
            }
        }
        .lineLimit(1)
        .frame(maxHeight: .infinity)
        .overlay(alignment: .top) { Palette.line.frame(height: 1) }
        .accessibilityElement(children: .combine)
    }

    private func main(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13, weight: .semibold))
            .strikethrough(change.isGone)
            .foregroundStyle(change.isGone ? Palette.grey : Palette.text)
    }

    private func detail(_ text: String) -> some View {
        Text(text).font(.system(size: 10.5)).foregroundStyle(Palette.grey)
    }

    /// "2027-03-03" as "Mar 3".
    private var day: String {
        let parts = change.date.split(separator: "-").compactMap { Int($0) }
        let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        guard parts.count == 3, (1...12).contains(parts[1]) else { return change.date }
        return "\(months[parts[1] - 1]) \(parts[2])"
    }
}

/// "2:04 PM", with the day in front when it isn't today.
private func clock(_ date: Date, now: Date) -> String {
    let time = date.formatted(date: .omitted, time: .shortened)
    if Calendar.current.isDate(date, inSameDayAs: now) { return time }
    return date.formatted(.dateTime.month(.abbreviated).day()) + ", " + time
}

/// The site's light and dark colours.
enum Palette {
    static let surface = dynamic(0xFFFFFF, 0x262628)
    static let line = dynamic(0xD1DCE8, 0x414145)
    static let text = dynamic(0x1A2533, 0xEDEDED)
    static let grey = dynamic(0x66778A, 0x9A9AA0)
    static let blue = dynamic(0x1E5A9C, 0x8BB8F0)
    static let green = dynamic(0x047857, 0x5CC98A)
    static let greenPale = dynamic(0xD1FAE5, 0x1C3328)
    static let red = dynamic(0xB42318, 0xF08A80)
    static let redPale = dynamic(0xFDE8E7, 0x432423)

    private static func dynamic(_ light: Int, _ dark: Int) -> Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? rgb(dark) : rgb(light) })
    }

    private static func rgb(_ hex: Int) -> UIColor {
        UIColor(red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}
