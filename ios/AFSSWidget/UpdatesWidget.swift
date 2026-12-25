import AppIntents
import SwiftUI
import WidgetKit

@main
struct AFSSWidgets: WidgetBundle {
    var body: some Widget { UpdatesWidget() }
}

/// Upgrade space on the user's alerted saved searches. The Worker decides what's
/// on it and how it's laid out; see WidgetLayout.swift.
struct UpdatesWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "UpgradeUpdates", provider: UpdatesProvider()) { entry in
            UpdatesView(entry: entry)
                .containerBackground(entry.background, for: .widget)
        }
        .configurationDisplayName("United Upgrades")
        .description("Open upgrade space on your saved searches, with what's new.")
        .supportedFamilies([.systemMedium])
        .contentMarginsDisabled()
    }
}

/// Every button: goes to a part of a page and, with `refresh`, asks for new results.
/// The widget redraws by itself once this returns.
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
        return UpdatesEntry(date: now, content: .updates(Updates(dataAt: now, searches: [
            SearchSummary(name: "London long weekend", out: 6, back: 9),
            SearchSummary(name: "Spring in Japan", out: 5, back: nil),
            SearchSummary(name: "Summer in Italy", out: 0, back: 4),
        ], layout: nil), page: 0, part: 0))
    }

    var background: Color {
        guard case .updates(let updates, _, _) = content else { return Palette.background }
        return Color(css: updates.layout?.background) ?? Palette.background
    }
}

// MARK: - Views

struct UpdatesView: View {
    let entry: UpdatesEntry

    var body: some View {
        if case .updates(let updates, let page, let part) = entry.content,
           let screen = updates.layout?.screen(page: page, part: part) {
            LayoutView(node: screen, now: entry.date)
        } else {
            plain
        }
    }

    /// Without a layout: a message, or the searches and their counts.
    private var plain: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Button(intent: TurnPageIntent(page: 0, refresh: true)) {
                    Label("United Upgrades", systemImage: "airplane")
                        .font(.system(size: 12.5, weight: .bold))
                        .frame(maxHeight: .infinity)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Checks for new results")
                Spacer()
                if case .updates(let updates, _, _) = entry.content {
                    Text("Updated " + clock(updates.dataAt, now: entry.date)).font(.system(size: 11))
                }
            }
            .foregroundStyle(Palette.muted)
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
            case .updates(let updates, _, _):
                VStack(spacing: 0) {
                    ForEach(Array(updates.searches.prefix(6).enumerated()), id: \.offset) { _, search in
                        HStack(spacing: 9) {
                            Text(search.name)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Palette.ink)
                                .minimumScaleFactor(0.8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(counts(search))
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundStyle(Palette.green)
                                .fixedSize()
                        }
                        .lineLimit(1)
                        .frame(maxHeight: .infinity)
                        .overlay(alignment: .top) { Palette.divider.frame(height: 1) }
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 11)
        .padding(.bottom, 7)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func counts(_ search: SearchSummary) -> String {
        guard let out = search.out else { return "Not checked" }
        guard let back = search.back else { return "\(out) OPEN" }
        return "\(out) OUT  \(back) BACK"
    }

    private func message(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Palette.ink)
            Text(detail).font(.system(size: 12)).foregroundStyle(Palette.muted)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

/// "2:04 PM", with the day in front when it isn't today.
func clock(_ date: Date, now: Date) -> String {
    let time = date.formatted(date: .omitted, time: .shortened)
    if Calendar.current.isDate(date, inSameDayAs: now) { return time }
    return date.formatted(.dateTime.month(.abbreviated).day()) + ", " + time
}

/// The Trips widgets' colours, so the two sit together on the Home Screen: Palette
/// in Trips' UpcomingWidget.swift, dividerColor in DashboardWidget.swift and
/// okGreen in TodayWidget.swift. As there, the same in light and dark.
enum Palette {
    static let background = Color(hex: 0x333D37)
    static let ink        = Color(hex: 0xEAF0EC)
    static let muted      = Color(hex: 0xB0BCB3)
    static let divider    = Color(hex: 0x5B6B60)
    static let green      = Color(hex: 0x9FD3A8)
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }

    /// "#EB9163"
    init?(css: String?) {
        guard let css, css.count == 7, css.hasPrefix("#"), let hex = UInt32(css.dropFirst(), radix: 16) else { return nil }
        self.init(hex: hex)
    }
}
