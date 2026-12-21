import AppKit
import SwiftUI
import BCFilter
import BCModel
import BCStreaming
import BCTransport
import UserNotifications

@main
struct BetterConsoleApp: App {
    static let mainWindowID = "main"
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Window("BetterConsole", id: BetterConsoleApp.mainWindowID) {
            RootView(
                registry: appDelegate.environment.registry,
                library: appDelegate.environment.library,
                workspace: appDelegate.environment.workspace,
                crashReports: appDelegate.environment.crashReports,
                deviceSelection: appDelegate.environment.deviceSelection)
        }
        .defaultSize(width: 1100, height: 700)
        .commands {
            CommandGroup(after: .newItem) { OpenLogCommands(environment: appDelegate.environment) }
            // After, not replacing: `.saveItem` also holds Close (⌘W) and Close All (⌥⌘W).
            CommandGroup(after: .saveItem) { SaveLogsCommand() }
            // Replaces "BetterConsole Help", which only says help isn't available.
            CommandGroup(replacing: .help) {
                Button("Editor Documentation") { FilterEditorHelp.open() }
            }
        }

        Settings {
            SettingsView(environment: appDelegate.environment)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Created once with the delegate, so it outlives any view.
    let environment = AppEnvironment.live()

    /// Before launch finishes, so the notification click that launched the app is delivered.
    func applicationWillFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        environment.start()
        environment.startProbeIfRequested()
    }

    /// Files opened from Finder (double-click, drag onto the app or its Dock icon, Open With)
    /// and from the Dock's recent items: one window each, a report window for `.ips` and `.diag`.
    func application(_ application: NSApplication, open urls: [URL]) {
        OpenRouting.open(urls, environment: environment)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        // No orphaned `log` / `simctl` children after quit.
        ChildProcessRegistry.shared.terminateAll()
    }
}

/// Crash alerts: shown while BetterConsole is in front too; a click shows the report.
extension AppDelegate: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        guard let reportID = CrashNotifier.reportID(in: response.notification.request.content.userInfo)
        else { return }
        await MainActor.run {
            environment.crashReports.reveal(reportID: reportID)
            bringMainWindowForward()
        }
    }

    /// Activates the app and brings the main window forward, unminimizing it if needed, or
    /// reopens it if it was closed (RootView then selects Crash Reports).
    private func bringMainWindowForward() {
        NSApp.activate()
        guard let window = NSApp.windows.first(where: { Self.isMainWindow($0) }) else {
            environment.openWindow?(id: BetterConsoleApp.mainWindowID)
            return
        }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
    }

    /// SwiftUI names a `Window` scene's window by its id, and a `WindowGroup`'s by its id
    /// followed by "-AppWindow-<n>".
    private static func isMainWindow(_ window: NSWindow) -> Bool {
        guard let id = window.identifier?.rawValue else { return false }
        return id == BetterConsoleApp.mainWindowID
            || id.hasPrefix(BetterConsoleApp.mainWindowID + "-AppWindow-")
    }
}

struct RootView: View {
    let registry: SessionRegistry
    let library: FilterLibrary
    let workspace: FilterWorkspace
    let crashReports: CrashReportsModel
    let deviceSelection: DeviceSelectionRequest
    @State private var selection: LogDevice.ID? = "local"

    var body: some View {
        NavigationSplitView {
            DeviceSidebar(rows: registry.rows, selection: $selection)
                .navigationSplitViewColumnWidth(min: 180, ideal: 220, max: 320)
        } detail: {
            if selection == CrashReportsView.sidebarID {
                CrashReportsView(model: crashReports)
            } else if let selection, let session = registry.session(for: selection) {
                LogView(session: session, library: library, workspace: workspace)
                    .id(selection)
            } else {
                ContentUnavailableView("No Device Selected", systemImage: "sidebar.left")
            }
        }
        .filterLibraryAlerts(library: library)
        .onChange(of: registry.rows) {
            // Crash Reports is not a device row, so device changes leave it selected.
            guard selection != CrashReportsView.sidebarID else { return }
            // The selected row is gone (device vanished with nothing to show, or its logs
            // were cleared while disconnected): fall back to this Mac.
            let valid = registry.validSelection(selection)
            if valid != selection { selection = valid }
        }
        // A crash notification was clicked; `initial` covers a click that launched the app.
        .onChange(of: crashReports.revealRequest, initial: true) {
            if crashReports.pendingReveal != nil { selection = CrashReportsView.sidebarID }
        }
        // An MCP tool acted on a device: show it, without activating the app or raising the
        // window (the user keeps working where they are).
        .onChange(of: deviceSelection.deviceID, initial: true) {
            if let id = deviceSelection.consume() { selection = id }
        }
    }
}
