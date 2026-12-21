import AppKit
import BCCrashReports
import SwiftUI

/// The apps with crash reports in DiagnosticReports, each expandable to its reports, beside
/// the selected report's text.
struct CrashReportsView: View {
    /// The sidebar tag of this screen; not a device ID.
    static let sidebarID = "crash-reports"

    let model: CrashReportsModel
    @State private var selection: CrashRowID?
    @State private var expanded: Set<CrashApp.ID> = []
    @State private var trashCandidate: CrashApp?
    @State private var trashFailures = 0
    @State private var showsNotificationsOff = false

    var body: some View {
        Group {
            if model.apps.isEmpty {
                ContentUnavailableView(
                    "No Crash Reports", systemImage: "exclamationmark.triangle",
                    description: Text("BetterConsole looks in ~/Library/Logs/DiagnosticReports."))
            } else {
                HSplitView {
                    table
                        .frame(minWidth: 380, idealWidth: 480)
                    reportPane
                        .frame(minWidth: 300, maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .onAppear(perform: consumePendingReveal)
        .onChange(of: model.pendingReveal) { consumePendingReveal() }
        .onChange(of: model.apps) {
            selection = CrashTableState.validSelection(selection, in: model.apps)
            consumePendingReveal()
        }
        .alert(
            trashCandidate.map { CrashCopy.trashPrompt(count: $0.count, appName: $0.displayName) } ?? "",
            isPresented: Binding(
                get: { trashCandidate != nil },
                set: { if !$0 { trashCandidate = nil } }),
            presenting: trashCandidate
        ) { app in
            Button("Move to Trash", role: .destructive) { moveToTrash(app) }
            Button("Cancel", role: .cancel) {}
        }
        .background {
            // Separate host views, so the failure alert can follow the confirmation.
            Color.clear
                .alert(
                    CrashCopy.trashFailures(trashFailures),
                    isPresented: Binding(
                        get: { trashFailures > 0 },
                        set: { if !$0 { trashFailures = 0 } })
                ) {
                    Button("OK") {}
                }
            Color.clear
                .alert("Notifications are off for BetterConsole", isPresented: $showsNotificationsOff) {
                    Button("Open System Settings") { openNotificationSettings() }
                    Button("OK", role: .cancel) {}
                }
        }
    }

    // MARK: Table

    private var table: some View {
        Table(of: CrashRow.self, selection: $selection) {
            TableColumn("App") { row in
                switch row {
                case .app(let app): Text(app.displayName).help(app.id)
                case .report(let report): Text(report.date, format: Self.reportTime)
                }
            }
            .width(min: 140, ideal: 200)
            TableColumn("Crashes") { row in
                switch row {
                case .app(let app): Text(app.count, format: .number).monospacedDigit()
                case .report: Text("—").foregroundStyle(.tertiary)
                }
            }
            .width(min: 50, ideal: 60, max: 80)
            TableColumn("Last Crash") { row in
                switch row {
                case .app(let app): Text(app.lastCrash, format: Self.lastCrashTime)
                case .report(let report): Text(Self.version(of: report)).foregroundStyle(.secondary)
                }
            }
            .width(min: 120, ideal: 150)
            TableColumn("Alert") { row in
                if case .app(let app) = row { bell(for: app) }
            }
            .width(min: 36, ideal: 40, max: 50)
        } rows: {
            ForEach(model.apps) { app in
                DisclosureTableRow(CrashRow.app(app), isExpanded: isExpanded(app.id)) {
                    ForEach(app.reports) { report in
                        TableRow(CrashRow.report(report))
                    }
                }
            }
        }
        // Table-level, keyed by the clicked row, so report rows get no menu.
        .contextMenu(forSelectionType: CrashRowID.self) { rows in
            if rows.count == 1, case .app(let id)? = rows.first,
               let app = model.apps.first(where: { $0.id == id }) {
                menu(for: app)
            }
        }
    }

    private func bell(for app: CrashApp) -> some View {
        let on = model.alerts.isOn(app.id)
        return Button {
            setAlert(app, on: !on)
        } label: {
            Image(systemName: on ? "bell.fill" : "bell")
                .foregroundStyle(on ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
        }
        .buttonStyle(.borderless)
        .help(on ? "Turn Off Crash Alert" : "Turn On Crash Alert")
        .accessibilityLabel(on ? "Crash alert on" : "Crash alert off")
    }

    @ViewBuilder
    private func menu(for app: CrashApp) -> some View {
        let on = model.alerts.isOn(app.id)
        Button(on ? "Turn Off Crash Alert" : "Turn On Crash Alert") { setAlert(app, on: !on) }
        Divider()
        Button("Move All Reports to Trash…") { trashCandidate = app }
    }

    private func isExpanded(_ id: CrashApp.ID) -> Binding<Bool> {
        Binding(
            get: { expanded.contains(id) },
            set: { if $0 { expanded.insert(id) } else { expanded.remove(id) } })
    }

    // MARK: Report pane

    @ViewBuilder
    private var reportPane: some View {
        if let report = CrashTableState.selectedReport(selection, in: model.apps) {
            ReportTextView(url: report.url)
        } else {
            Text("Select a crash report")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: Actions

    private func setAlert(_ app: CrashApp, on: Bool) {
        Task {
            if await !model.setAlert(app.id, on: on) { showsNotificationsOff = true }
        }
    }

    /// Trashes the app's reports as they are now (a crash may have arrived while the
    /// confirmation was open); nothing if the app is gone.
    private func moveToTrash(_ candidate: CrashApp) {
        guard let app = model.apps.first(where: { $0.id == candidate.id }) else { return }
        let failures = model.moveToTrash(app)
        guard failures > 0 else { return }
        // A second alert presented while the confirmation sheet is still animating out is
        // dropped; wait past that animation.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { trashFailures = failures }
    }

    private func openNotificationSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")
        else { return }
        NSWorkspace.shared.open(url)
    }

    /// A notification click: expand the report's app and select the report. Kept pending
    /// until a scan has found the report (on a cold launch the first scan may still run).
    private func consumePendingReveal() {
        guard let reportID = model.pendingReveal,
              let target = CrashTableState.reveal(reportID, in: model.apps)
        else { return }
        expanded.insert(target.appID)
        selection = target.row
        model.pendingReveal = nil
    }

    // MARK: Formatting

    private static let lastCrashTime = Date.FormatStyle(date: .abbreviated, time: .shortened)
    private static let reportTime = Date.FormatStyle(date: .abbreviated, time: .standard)

    private static func version(of report: CrashReport) -> String {
        switch (report.appVersion, report.buildVersion) {
        case let (version?, build?): "\(version) (\(build))"
        case let (version?, nil): version
        case let (nil, build?): "(\(build))"
        case (nil, nil): ""
        }
    }
}
