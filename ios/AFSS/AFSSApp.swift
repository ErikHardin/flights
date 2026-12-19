import SwiftUI
import BackgroundTasks

@main
struct AFSSApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var refresher = UpgradeRefresher.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(refresher)
        }
        .onChange(of: scenePhase) { phase in
            switch phase {
            case .active:
                Task { await refresher.refreshIfStale(trigger: .foreground) }
            case .background:
                UpgradeRefresher.scheduleBackgroundRefresh()
            default:
                break
            }
        }
        // iOS decides when, and whether, this runs: usually a few times a day,
        // never after the app has been swiped away.
        .backgroundTask(.appRefresh(Config.refreshTaskID)) {
            await UpgradeRefresher.shared.backgroundRefresh()
        }
    }
}
