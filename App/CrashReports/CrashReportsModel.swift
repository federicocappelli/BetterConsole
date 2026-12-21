import BCCrashReports
import Foundation
import Observation
import os

let crashReportsLog = Logger(subsystem: "app.betterconsole.BetterConsole", category: "crash-reports")

/// The crash reports in DiagnosticReports, grouped by app, kept current by a folder watcher
/// from launch, and the alerts that announce new crashes.
@MainActor
@Observable
final class CrashReportsModel {
    /// Apps newest crash first.
    private(set) var apps: [CrashApp] = []
    let alerts: CrashAlertSettings
    /// Set by a notification click; the screen consumes it (expand app, select report).
    var pendingReveal: CrashReport.ID?
    /// Bumped by a notification click so RootView selects Crash Reports.
    private(set) var revealRequest = 0

    @ObservationIgnored private let folder: URL
    @ObservationIgnored private let notifier: CrashNotifier
    @ObservationIgnored private let scanner: ScanWorker
    @ObservationIgnored private var watcher: DiagnosticReportsWatcher?
    /// Every report of the latest scan, less those moved to the Trash since.
    @ObservationIgnored private var reports: [CrashReport] = []

    init(
        folder: URL = CrashReportScanner.defaultFolder,
        alerts: CrashAlertSettings = CrashAlertSettings(),
        notifier: CrashNotifier = CrashNotifier()
    ) {
        self.folder = folder
        self.alerts = alerts
        self.notifier = notifier
        self.scanner = ScanWorker(folder: folder)
    }

    /// First scan (which only records what exists) and the folder watcher. Idempotent.
    func start() {
        guard watcher == nil else { return }
        let watcher = DiagnosticReportsWatcher(folder: folder) { [weak self] in
            Task { @MainActor in self?.rescan() }
        }
        self.watcher = watcher
        rescan()
        watcher.start()
    }

    /// Turning an alert on asks for notification permission first; false when it is denied
    /// (the alert stays off).
    func setAlert(_ appKey: String, on: Bool) async -> Bool {
        if on {
            guard await notifier.requestAuthorization() else { return false }
        }
        alerts.set(appKey, on: on)
        return true
    }

    /// Moves every report of `app` to the Trash and drops the trashed ones from the list at
    /// once (the next scan confirms). Returns how many could not be trashed.
    func moveToTrash(_ app: CrashApp) -> Int {
        var trashed: Set<CrashReport.ID> = []
        for report in app.reports {
            do {
                try FileManager.default.trashItem(at: report.url, resultingItemURL: nil)
                trashed.insert(report.id)
            } catch {
                crashReportsLog.error(
                    "Could not move \(report.url.path, privacy: .public) to the Trash: \(error, privacy: .public)")
            }
        }
        if !trashed.isEmpty {
            reports.removeAll { $0.appKey == app.id && trashed.contains($0.id) }
            apps = CrashGrouping.group(reports)
        }
        return app.reports.count - trashed.count
    }

    /// Shows a report from a notification click.
    func reveal(reportID: CrashReport.ID) {
        pendingReveal = reportID
        revealRequest += 1
    }

    private func rescan() {
        let scanner = self.scanner
        scanner.queue.async { [weak self] in
            let result = scanner.scan()
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.apply(result) }
            }
        }
    }

    private func apply(_ result: ScanWorker.Result) {
        reports = result.reports
        let grouped = CrashGrouping.group(result.reports)
        if grouped != apps { apps = grouped }
        // Alerts are read here, not when the scan was queued, so one turned on mid-scan counts.
        for report in result.newReports where alerts.isOn(report.appKey) {
            notifier.announce(report)
        }
    }
}

/// The scanner and the new-crash detector, used only on `queue`.
private final class ScanWorker: @unchecked Sendable {
    struct Result: Sendable {
        var reports: [CrashReport]
        var newReports: [CrashReport]
    }

    let queue = DispatchQueue(label: "app.betterconsole.crash-reports.scan")
    private let scanner: CrashReportScanner
    private var detector = NewCrashDetector()

    init(folder: URL) {
        scanner = CrashReportScanner(folder: folder)
    }

    /// Call on `queue` only.
    func scan() -> Result {
        dispatchPrecondition(condition: .onQueue(queue))
        let reports = scanner.scan()
        return Result(reports: reports, newReports: detector.newReports(in: reports))
    }
}
