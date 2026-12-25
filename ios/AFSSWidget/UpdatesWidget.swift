import AppIntents
import SwiftUI
import WidgetKit

@main
struct AFSSWidgets: WidgetBundle {
    var body: some Widget { UpdatesWidget() }
}

/// A page for each of the user's alerted saved searches: how many flights have
/// space now, and the ones that opened in the last 24 hours, newest first.
struct UpdatesWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "UpgradeUpdates", provider: UpdatesProvider()) { entry in
            UpdatesView(entry: entry)
                .containerBackground(Palette.background, for: .widget)
        }
        .configurationDisplayName("United Upgrades")
        .description("What opened on your saved searches in the last 24 hours.")
        .supportedFamilies([.systemMedium])
        .contentMarginsDisabled()
    }
}

/// The ‹ and › buttons, and the plane, which goes to the first page. The widget redraws by itself once this returns.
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
        let flights = [
            NewFlight(cls: "PZ", date: "2027-03-03", from: "SFO", to: "LHR", seats: 2),
            NewFlight(cls: "PZ", date: "2027-03-08", from: "LHR", to: "EWR", seats: 9),
            NewFlight(cls: "PZ", date: "2027-03-04", from: "IAD", to: "LHR", seats: 4),
        ]
        let search = SearchSummary(name: "London long weekend", detail: "North America (US) ⇄ Europe · PZ",
                                   out: 6, back: 9, newCount: flights.count, flights: flights)
        return UpdatesEntry(date: now, content: .updates(
            Updates(dataAt: now, newCount: flights.count, searches: [search]), page: 0))
    }
}

// MARK: - Views

struct UpdatesView: View {
    let entry: UpdatesEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                // Back to the first page. The title is part of it: a tap that
                // misses a button opens the app.
                Button(intent: TurnPageIntent(page: 0)) {
                    Label("United Upgrades", systemImage: "airplane")
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(Palette.muted)
                        .frame(maxHeight: .infinity)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Goes to the first page")
                Spacer()
                if let headerTime {
                    Text(headerTime)
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.muted)
                }
            }
            .lineLimit(1)
            .frame(height: 16)
            .padding(.bottom, 3)

            switch entry.content {
            case .signedOut:
                message("Not signed in", "Open the app and sign in to see your updates.")
            case .failed:
                message("Couldn't load updates", "It will try again in a few minutes.")
            case .updates(let updates, _) where updates.searches.isEmpty:
                message("No alerts on", "Tap the bell on a saved upgrade search in the app.")
            case .updates(let updates, let page):
                SearchPages(updates: updates, page: page)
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
              !updates.searches.isEmpty else { return nil }
        return "Updated " + clock(updates.dataAt, now: entry.date)
    }

    private func message(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Palette.ink)
            Text(detail).font(.system(size: 12)).foregroundStyle(Palette.muted)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

/// One search, with a line underneath and the page buttons when there are more.
private struct SearchPages: View {
    let updates: Updates
    let page: Int

    private var pages: Int { updates.searches.count }
    private var shown: Int { min(max(page, 0), pages - 1) }

    var body: some View {
        VStack(spacing: 0) {
            Palette.divider.frame(height: 1).padding(.bottom, 3)
            SearchPage(search: updates.searches[shown])
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack(spacing: 0) {
                Text(updates.newCount == 0 ? "Nothing new in 24 hours" : "\(updates.newCount) new in 24 hours")
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.muted)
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
            .frame(height: 20)
        }
    }

    private func turn(_ symbol: String, to target: Int, label: String) -> some View {
        let possible = target >= 0 && target < pages
        return Button(intent: TurnPageIntent(page: target)) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(possible ? Palette.terracotta : Palette.divider)
                .frame(width: 38, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!possible)
        .accessibilityLabel(label)
    }
}

/// A saved search: its name, "6 OPEN" (or "6 OUT" and "4 BACK" for a round trip),
/// and up to ten new flights in two columns.
private struct SearchPage: View {
    private static let rows = 5
    let search: SearchSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                Text(search.name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                counts.fixedSize()
            }
            .frame(height: 16)
            HStack(spacing: 9) {
                Text(search.detail)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Palette.muted)
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let newLabel {
                    Text(newLabel)
                        .font(.system(size: 10.5))
                        .foregroundStyle(Palette.green)
                        .fixedSize()
                }
            }
            .frame(height: 13)
            .padding(.bottom, 3)
            if search.flights.isEmpty {
                Text(search.out == nil ? "" : "Nothing new")
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.muted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 0) {
                    ForEach(0..<Self.rows, id: \.self) { row in
                        HStack(spacing: 14) {
                            cell(row * 2)
                            cell(row * 2 + 1)
                        }
                        .frame(maxHeight: .infinity)
                    }
                }
            }
        }
        .lineLimit(1)
    }

    /// "8 new", or "10 of 14 new" when they don't all fit.
    private var newLabel: String? {
        let listed = min(search.flights.count, Self.rows * 2)
        if listed == 0 { return nil }
        return listed < search.newCount ? "\(listed) of \(search.newCount) new" : "\(listed) new"
    }

    @ViewBuilder private func cell(_ i: Int) -> some View {
        if i < search.flights.count {
            FlightCell(flight: search.flights[i])
        } else {
            Color.clear.frame(maxWidth: .infinity)
        }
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

/// "SFO → LHR  Mar 3", and "PZ 2" at the end.
private struct FlightCell: View {
    let flight: NewFlight

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text("\(flight.from) → \(flight.to)")
                .fontWeight(.semibold)
                .foregroundStyle(Palette.ink)
            Text(day).foregroundStyle(Palette.muted)
            Spacer(minLength: 2)
            Text("\(flight.cls) \(flight.seats)")
                .fontWeight(.semibold)
                .foregroundStyle(Palette.green)
        }
        .font(.system(size: 10.5))
        .minimumScaleFactor(0.8)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    /// "2027-03-03" as "Mar 3".
    private var day: String {
        let parts = flight.date.split(separator: "-").compactMap { Int($0) }
        let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        guard parts.count == 3, (1...12).contains(parts[1]) else { return flight.date }
        return "\(months[parts[1] - 1]) \(parts[2])"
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
