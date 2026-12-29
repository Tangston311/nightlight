import BackgroundTasks
import SwiftUI

@main
struct NightlightApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var monitor = Monitor.shared

    private static let refreshID = (Bundle.main.bundleIdentifier ?? "") + ".refresh"

    init() {
        Notifier.shared.install()
        // Also runs when iOS launches the app in the background.
        Monitor.shared.start()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(monitor)
        }
        .onChange(of: scenePhase) { previous, phase in
            switch phase {
            case .active:
                monitor.checkNow()
                monitor.bringWidgetUpToDate()
            case .inactive:
                // Also passes through here on the way in, when there's nothing to do.
                if previous == .active { monitor.updateWidgetOnLeaving() }
            case .background: Self.scheduleRefresh()
            default: break
            }
        }
        // Backup only: iOS decides when this runs, and it can be hours apart.
        .backgroundTask(.appRefresh(Self.refreshID)) {
            await Self.scheduleRefresh()
            _ = await Monitor.shared.refresh()
        }
    }

    @MainActor
    private static func scheduleRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: refreshID)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 5 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }
}

struct RootView: View {
    @Environment(Monitor.self) private var monitor
    @State private var tab = RootView.firstTab

    enum Screen: Hashable { case now, trends, settings }

    init() {}

    private static var firstTab: Screen {
        #if DEBUG
        switch Demo.requested?.screen {
        case "trends": return .trends
        case "settings": return .settings
        default: break
        }
        #endif
        return .now
    }

    var body: some View {
        if monitor.hasAccount {
            // The system tab bar provides Liquid Glass and moves itself to suit
            // the outer and inner displays.
            TabView(selection: $tab) {
                Tab("Now", systemImage: "drop.fill", value: Screen.now) { NowView() }
                Tab("Trends", systemImage: "chart.xyaxis.line", value: Screen.trends) { TrendsView() }
                Tab("Settings", systemImage: "gearshape.fill", value: Screen.settings) { SettingsView() }
            }
        } else {
            SignInView()
        }
    }
}
