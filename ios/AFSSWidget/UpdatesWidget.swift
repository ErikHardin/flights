import AppIntents
import SwiftUI
import WidgetKit

@main
struct AFSSWidgets: WidgetBundle {
    var body: some Widget { UpdatesWidget() }
}

/// Flights that opened or went on the user's alerted saved searches in the last
/// 24 hours, newest first, then how many flights have space now on each
/// search, three rows to a page.
struct UpdatesWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "UpgradeUpdates", provider: UpdatesProvider()) { entry in
            UpdatesView(entry: entry)
                .containerBackground(Palette.background, for: .widget)
        }
        .configurationDisplayName("United Upgrades")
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
            FlightChange(kind: "new", at: now, cls: "PZ", date: "2027-03-03", flight: "UA901", from: "SFO", to: "LHR", seats: 2, search: "London long weekend"),
            FlightChange(kind: "gone", at: now.addingTimeInterval(-3600), cls: "PZ", date: "2027-04-14", flight: "UA79", from: "EWR", to: "NRT", seats: 0, search: "Spring in Japan"),
            FlightChange(kind: "new", at: now.addingTimeInterval(-3 * 3600), cls: "PN", date: "2027-01-09", flight: "UA46", from: "IAH", to: "FRA", seats: 4, search: "Frankfurt"),
        ]
        return UpdatesEntry(date: now, content: .updates(
            Updates(dataAt: now, searches: [], changes: changes), page: 0))
    }
}

// MARK: - Views

struct UpdatesView: View {
    let entry: UpdatesEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Label("United Upgrades", systemImage: "airplane")
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(Palette.muted)
                Spacer()
                if let headerTime {
                    Text(headerTime)
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.muted)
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
            case .updates(let updates, _) where updates.searches.isEmpty && updates.changes.isEmpty:
                message("No alerts on", "Tap the bell on a saved upgrade search in the app.")
            case .updates(let updates, let page):
                PagedRows(items: rows(updates), page: page, footer: changeSummary(updates.changes)) { row in
                    switch row {
                    case .change(let change): ChangeRow(change: change, now: entry.date)
                    case .search(let search): SearchRow(search: search)
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 11)
        .padding(.bottom, 7)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    /// When the upgrade file was saved, or the time of the live search.
    private var headerTime: String? {
        guard case .updates(let updates, _) = entry.content,
              !(updates.searches.isEmpty && updates.changes.isEmpty) else { return nil }
        return "Updated " + clock(updates.dataAt, now: entry.date)
    }

    private func message(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Palette.ink)
            Text(detail).font(.system(size: 12)).foregroundStyle(Palette.muted)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private enum Row {
        case change(FlightChange)
        case search(SearchSummary)
    }

    /// What changed, then what's still available.
    private func rows(_ updates: Updates) -> [Row] {
        updates.changes.map { Row.change($0) } + updates.searches.map { Row.search($0) }
    }

    private func changeSummary(_ changes: [FlightChange]) -> String {
        if changes.isEmpty { return "No changes in 24 hours" }
        let gone = changes.filter(\.isGone).count
        return "\(changes.count - gone) new, \(gone) gone in 24 hours"
    }
}

/// Three rows, with a line underneath and the page buttons when there are more.
private struct PagedRows<Item, Row: View>: View {
    let items: [Item]
    let page: Int
    let footer: String
    @ViewBuilder let row: (Item) -> Row

    private var pages: Int { (items.count + UpdatesStore.rowsPerPage - 1) / UpdatesStore.rowsPerPage }
    private var shown: Int { min(max(page, 0), pages - 1) }

    var body: some View {
        let first = shown * UpdatesStore.rowsPerPage
        VStack(spacing: 0) {
            ForEach(0..<UpdatesStore.rowsPerPage, id: \.self) { i in
                Group {
                    if first + i < items.count {
                        row(items[first + i])
                            .lineLimit(1)
                            .frame(maxHeight: .infinity)
                            .overlay(alignment: .top) { Palette.divider.frame(height: 1) }
                            .accessibilityElement(children: .combine)
                    } else {
                        Color.clear
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            HStack(spacing: 0) {
                Text(footer).font(.system(size: 11)).foregroundStyle(Palette.muted)
                Spacer()
                if pages > 1 {
                    turn("chevron.left", to: shown - 1, label: "Previous page")
                    Text("\(shown + 1) of \(pages)")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Palette.terracotta)
                    turn("chevron.right", to: shown + 1, label: "Next page")
                }
            }
            .lineLimit(1)
            .frame(height: 24)
        }
    }

    private func turn(_ symbol: String, to target: Int, label: String) -> some View {
        let possible = target >= 0 && target < pages
        return Button(intent: TurnPageIntent(page: target)) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(possible ? Palette.terracotta : Palette.divider)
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
            Pill(text: change.isGone ? "GONE" : "NEW", color: change.isGone ? Palette.terracotta : Palette.green)
            VStack(alignment: .leading, spacing: 0) {
                if let search = change.search, !search.isEmpty {
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        main("\(change.from) → \(change.to)")
                        detail("\(change.flight) · \(day)")
                    }
                    detail((change.also ?? 0) > 0 ? "\(search) +\(change.also ?? 0)" : search)
                        .minimumScaleFactor(0.8)
                } else {
                    main("\(change.from) → \(change.to)")
                    detail("\(change.flight) · \(day)")
                }
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 0) {
                main(change.isGone ? change.cls : "\(change.cls) \(change.seats)")
                detail(clock(change.at, now: now))
            }
        }
    }

    private func main(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13, weight: .semibold))
            .strikethrough(change.isGone)
            .foregroundStyle(change.isGone ? Palette.muted : Palette.ink)
    }

    private func detail(_ text: String) -> some View {
        Text(text).font(.system(size: 10.5)).foregroundStyle(Palette.muted)
    }

    /// "2027-03-03" as "Mar 3".
    private var day: String {
        let parts = change.date.split(separator: "-").compactMap { Int($0) }
        let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        guard parts.count == 3, (1...12).contains(parts[1]) else { return change.date }
        return "\(months[parts[1] - 1]) \(parts[2])"
    }
}

/// A saved search: its name across the row, then "6 OPEN" beside the route, or
/// "6 OUT" and "4 BACK" for a round trip.
private struct SearchRow: View {
    let search: SearchSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(search.name)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Palette.ink)
                .minimumScaleFactor(0.8)
            HStack(spacing: 9) {
                Text(search.detail)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Palette.muted)
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                counts.fixedSize()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var counts: some View {
        if let out = search.out {
            if out + (search.back ?? 0) == 0 {
                note("No space")
            } else if let back = search.back {
                HStack(spacing: 9) {
                    count(out, "OUT")
                    count(back, "BACK")
                }
            } else {
                count(out, "OPEN")
            }
        } else {
            note("Not checked")
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 10.5)).foregroundStyle(Palette.muted)
    }

    private func count(_ n: Int, _ label: String) -> some View {
        Text("\(n) \(label)")
            .font(.system(size: 10.5, weight: .bold))
            .foregroundStyle(n > 0 ? Palette.green : Palette.muted)
    }
}

private struct Pill: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .frame(minWidth: 44, minHeight: 18)
            .background(Palette.sand, in: RoundedRectangle(cornerRadius: 8))
    }
}

/// "2:04 PM", with the day in front when it isn't today.
private func clock(_ date: Date, now: Date) -> String {
    let time = date.formatted(date: .omitted, time: .shortened)
    if Calendar.current.isDate(date, inSameDayAs: now) { return time }
    return date.formatted(.dateTime.month(.abbreviated).day()) + ", " + time
}

/// The Trips widgets' colours, so the two sit together on the Home Screen: Palette
/// in Trips' UpcomingWidget.swift, dividerColor in DashboardWidget.swift and
/// okGreen in TodayWidget.swift. As there, the same in light and dark.
enum Palette {
    static let background = Color(hex: 0x333D37)
    static let terracotta = Color(hex: 0xEB9163)
    static let ink        = Color(hex: 0xEAF0EC)
    static let muted      = Color(hex: 0xB0BCB3)
    static let sand       = Color(hex: 0x414D45)
    static let divider    = Color(hex: 0x5B6B60)
    static let green      = Color(hex: 0x9FD3A8)
}

private extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}
