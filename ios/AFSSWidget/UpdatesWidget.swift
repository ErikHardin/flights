import AppIntents
import SwiftUI
import WidgetKit

@main
struct AFSSWidgets: WidgetBundle {
    var body: some Widget { UpdatesWidget() }
}

/// A page for each of the user's alerted saved searches: its flights with
/// space now, ten at a time, the ones that opened in the last 24 hours first.
struct UpdatesWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "UpgradeUpdates", provider: UpdatesProvider()) { entry in
            UpdatesView(entry: entry)
                .containerBackground(Palette.background, for: .widget)
        }
        .configurationDisplayName("United Upgrades")
        .description("Open upgrade space on your saved searches, with what's new.")
        .supportedFamilies([.systemMedium])
        .contentMarginsDisabled()
    }
}

/// The ‹ and › buttons, the next ten flights, and the plane, which goes to the
/// first page and asks for new results. The widget redraws by itself once this
/// returns.
struct TurnPageIntent: AppIntent {
    static var title: LocalizedStringResource = "Turn page"
    static var isDiscoverable = false

    @Parameter(title: "Page") var page: Int
    @Parameter(title: "Part") var part: Int
    @Parameter(title: "Refresh") var refresh: Bool

    init() {}
    init(page: Int, part: Int = 0, refresh: Bool = false) {
        self.page = page
        self.part = part
        self.refresh = refresh
    }

    func perform() async throws -> some IntentResult {
        UpdatesStore.tapped(page: page, part: part, refresh: refresh)
        return .result()
    }
}

// MARK: - Timeline

struct UpdatesEntry: TimelineEntry {
    enum Content {
        case signedOut
        case failed
        case updates(Updates, page: Int, part: Int)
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
            return (UpdatesEntry(date: now, content: .updates(updates, page: UpdatesStore.page, part: UpdatesStore.part)), next)
        }
    }
}

extension UpdatesEntry {
    /// Shown in the widget gallery.
    static var sample: UpdatesEntry {
        let now = Date()
        let flights = [
            OpenFlight(cls: "PZ", date: "2027-03-03", flight: "UA901", from: "SFO", to: "LHR", seats: 2, dep: "13:05", arr: "07:25", isNew: true),
            OpenFlight(cls: "PZ", date: "2027-03-08", flight: "UA883", from: "LHR", to: "EWR", seats: 9, dep: "09:00", arr: "12:10", isNew: true),
            OpenFlight(cls: "PZ", date: "2027-03-03", flight: "UA918", from: "IAD", to: "LHR", seats: 4, dep: "18:20", arr: "06:40", isNew: false),
        ]
        let search = SearchSummary(name: "London long weekend", detail: "North America (US) ⇄ Europe · PZ",
                                   out: 2, back: 1, openCount: flights.count, open: flights)
        return UpdatesEntry(date: now, content: .updates(
            Updates(dataAt: now, newCount: 2, searches: [search]), page: 0, part: 0))
    }
}

// MARK: - Views

struct UpdatesView: View {
    let entry: UpdatesEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                // Back to the first page, with the latest results. The title is part
                // of it: a tap that misses a button opens the app.
                Button(intent: TurnPageIntent(page: 0, refresh: true)) {
                    Label("United Upgrades", systemImage: "airplane")
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(Palette.muted)
                        .frame(maxHeight: .infinity)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Goes to the first page and checks for new results")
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
            case .updates(let updates, _, _) where updates.searches.isEmpty:
                message("No alerts on", "Tap the bell on a saved upgrade search in the app.")
            case .updates(let updates, let page, let part):
                SearchPages(updates: updates, page: page, part: part)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 11)
        .padding(.bottom, 7)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    /// When the upgrade file was saved, or the time of the live search.
    private var headerTime: String? {
        guard case .updates(let updates, _, _) = entry.content,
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
    let part: Int

    private var pages: Int { updates.searches.count }
    private var shown: Int { min(max(page, 0), pages - 1) }

    var body: some View {
        VStack(spacing: 0) {
            Palette.divider.frame(height: 1).padding(.bottom, 3)
            SearchPage(search: updates.searches[shown], page: shown, part: part)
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
/// and ten of its flights in two tables side by side. With more than ten,
/// "1–10 of 38 ›" goes to the next ten, and after the last to the first.
private struct SearchPage: View {
    private static let size = FlightTable.rows * 2
    let search: SearchSummary
    let page: Int
    let part: Int

    private var parts: Int { max((search.open.count + Self.size - 1) / Self.size, 1) }
    private var shown: Int { min(max(part, 0), parts - 1) }

    var body: some View {
        let flights = Array(search.open.dropFirst(shown * Self.size).prefix(Self.size))
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(search.name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Palette.ink)
                        .minimumScaleFactor(0.8)
                        .frame(height: 16)
                    Text(search.detail)
                        .font(.system(size: 10.5))
                        .foregroundStyle(Palette.muted)
                        .minimumScaleFactor(0.8)
                        .frame(height: 13)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if parts > 1 {
                    // The counts are part of the button, for a bigger target.
                    Button(intent: TurnPageIntent(page: page, part: (shown + 1) % parts)) {
                        VStack(alignment: .trailing, spacing: 0) {
                            counts.frame(height: 16)
                            Text("\(shown * Self.size + 1)–\(shown * Self.size + flights.count) of \(search.openCount) ›")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(Palette.terracotta)
                                .frame(height: 13)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Shows more flights")
                    .fixedSize()
                } else {
                    counts.frame(height: 29, alignment: .top).fixedSize()
                }
            }
            .padding(.bottom, 2)
            if flights.isEmpty {
                Text(search.out == nil ? "" : "Nothing open right now")
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.muted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 9) {
                    FlightTable(flights: Array(flights.prefix(FlightTable.rows)))
                    FlightTable(flights: Array(flights.dropFirst(FlightTable.rows)))
                }
            }
        }
        .lineLimit(1)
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

/// Date, route, local times and seats; the flight number where the times aren't
/// known. New flights are in bold white, the rest in grey. A date shows on its first
/// flight only, under a line. Empty when there are no flights for it.
private struct FlightTable: View {
    static let rows = 5
    let flights: [OpenFlight]

    var body: some View {
        VStack(spacing: 0) {
            if !flights.isEmpty {
                line(date: Text("Date"), route: Text("Route"), times: Text("Times"), seats: Text("Seats"))
                    .font(.system(size: 8.5, weight: .medium))
                    .foregroundStyle(Palette.muted)
                    .frame(height: 10)
                    .accessibilityHidden(true)
            }
            ForEach(0..<Self.rows, id: \.self) { i in
                Group {
                    if i < flights.count { row(i) } else { Color.clear }
                }
                .frame(minHeight: 0, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func row(_ i: Int) -> some View {
        let f = flights[i]
        let times = f.dep.isEmpty || f.arr.isEmpty ? "" : "\(clock12(f.dep))–\(clock12(f.arr))"
        let startsDate = i == 0 || flights[i - 1].date != f.date || flights[i - 1].isNew != f.isNew
        let color = f.isNew ? Palette.ink : Palette.muted
        return line(
            date: Text(startsDate ? day(f) : "").fontWeight(.semibold).foregroundColor(Palette.terracotta),
            route: Text("\(f.from)–\(f.to)").fontWeight(f.isNew ? .bold : .regular).foregroundColor(color),
            times: Text(times.isEmpty ? f.flight : times).font(.system(size: 8.1)).foregroundColor(color),
            seats: Text(f.seats > 0 ? "\(f.cls) \(f.seats)" : f.cls).fontWeight(.semibold).foregroundColor(Palette.green))
            .font(.system(size: 10))
            .minimumScaleFactor(0.8)
            .fixedSize(horizontal: false, vertical: true)
            .frame(minHeight: 0, maxHeight: .infinity)
            .overlay(alignment: .top) {
                if startsDate { Palette.divider.frame(height: 1) }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(f.isNew ? "New, " : "")\(day(f)), \(f.from) to \(f.to), \(f.flight), \(times), \(f.cls) \(f.seats)")
    }

    private func line(date: Text, route: Text, times: Text, seats: Text) -> some View {
        HStack(spacing: 0) {
            date.frame(width: 24, alignment: .leading)
            route.padding(.trailing, 2).frame(maxWidth: .infinity, alignment: .leading)
            times.padding(.trailing, 1).frame(width: 58, alignment: .leading)
            seats.fixedSize().frame(width: 22, alignment: .trailing)
        }
    }

    /// "20:05" as "8:05p".
    private func clock12(_ time: String) -> String {
        let parts = time.split(separator: ":")
        guard parts.count == 2, let hour = Int(parts[0]) else { return time }
        return "\(hour % 12 == 0 ? 12 : hour % 12):\(parts[1])\(hour >= 12 ? "p" : "a")"
    }

    /// "2027-03-03" as "3/3".
    private func day(_ f: OpenFlight) -> String {
        let parts = f.date.split(separator: "-").compactMap { Int($0) }
        return parts.count == 3 ? "\(parts[1])/\(parts[2])" : f.date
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
