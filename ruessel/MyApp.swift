import SwiftUI
import SwiftData
#if os(iOS)
import BackgroundTasks
#endif

@main struct MyApp: App {
    /// Identifier for the iOS background app refresh task (also listed in Info.plist).
    static let refreshTaskID = "de.kryptikk.ruessel.refresh"

    private let container: ModelContainer
    @State private var app: AppModel
    @Environment(\.scenePhase) private var scenePhase

    init() {
        do {
            let container = try ModelContainer.ruessel()
            self.container = container
            _app = State(initialValue: AppModel(container: container))
        } catch {
            fatalError("Datenbank konnte nicht geöffnet werden: \(error)")
        }
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(app)
                .task { await refreshLoop() }
        }
        .modelContainer(container)
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                Task { await app.applySyncedStates() }
            case .background:
                app.player.savePosition()
                Self.scheduleBackgroundRefresh()
            default:
                break
            }
        }
        .commands {
            CommandGroup(after: .newItem) {
                Button("Feed hinzufügen …") { app.isAddingFeed = true }
                    .keyboardShortcut("n")
                Button("Alle Feeds aktualisieren") { Task { await app.refresh() } }
                    .keyboardShortcut("r")
                    .disabled(app.isRefreshing)
            }
        }
        #if os(iOS)
        .backgroundTask(.appRefresh(Self.refreshTaskID)) {
            await Self.scheduleBackgroundRefresh()
            await app.refresh()
        }
        #endif

        #if os(macOS)
        Settings {
            SettingsView()
                .environment(app)
                .modelContainer(container)
        }
        #endif
    }

    /// Refreshes on launch and then periodically while the app is running.
    private func refreshLoop() async {
        await app.refresh()
        while !Task.isCancelled {
            let minutes = RefreshInterval.current.rawValue
            try? await Task.sleep(for: .seconds(max(minutes, 5) * 60))
            if RefreshInterval.current != .manual {
                await app.refresh()
            }
        }
    }

    /// Asks iOS to wake the app for a background refresh.
    static func scheduleBackgroundRefresh() {
        #if os(iOS)
        let interval = RefreshInterval.current
        guard interval != .manual else { return }
        let request = BGAppRefreshTaskRequest(identifier: refreshTaskID)
        request.earliestBeginDate = .now.addingTimeInterval(TimeInterval(interval.rawValue * 60))
        // Scheduling is best effort; a failed request just means no background refresh.
        BGTaskScheduler.shared.submitTaskRequest(request) { _ in }
        #endif
    }
}
