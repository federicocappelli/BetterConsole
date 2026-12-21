import BCCrashReports

/// Identity of a Crash Reports table row: the app key, or the report identity. Selection
/// and expansion are kept by these, so they survive rescans.
enum CrashRowID: Hashable, Sendable {
    case app(CrashApp.ID)
    case report(CrashReport.ID)
}

/// A row of the Crash Reports table: an app, or one of its reports nested under it.
enum CrashRow: Identifiable {
    case app(CrashApp)
    case report(CrashReport)

    var id: CrashRowID {
        switch self {
        case .app(let app): .app(app.id)
        case .report(let report): .report(report.id)
        }
    }
}

/// Selection and reveal rules of the Crash Reports table against the latest scan.
enum CrashTableState {
    /// `selection` if its row still exists in `apps`, else nil.
    static func validSelection(_ selection: CrashRowID?, in apps: [CrashApp]) -> CrashRowID? {
        switch selection {
        case .app(let id): apps.contains { $0.id == id } ? selection : nil
        case .report(let id): report(id, in: apps) != nil ? selection : nil
        case nil: nil
        }
    }

    /// The report the selection points at; nil for an app row, nothing, or a gone report.
    static func selectedReport(_ selection: CrashRowID?, in apps: [CrashApp]) -> CrashReport? {
        guard case .report(let id) = selection else { return nil }
        return report(id, in: apps)
    }

    /// The app to expand and the row to select to show `reportID`; nil while no scan has
    /// found that report yet (so a pending reveal keeps waiting).
    static func reveal(
        _ reportID: CrashReport.ID, in apps: [CrashApp]
    ) -> (appID: CrashApp.ID, row: CrashRowID)? {
        guard let app = apps.first(where: { $0.reports.contains { $0.id == reportID } })
        else { return nil }
        return (app.id, .report(reportID))
    }

    private static func report(_ id: CrashReport.ID, in apps: [CrashApp]) -> CrashReport? {
        for app in apps {
            if let report = app.reports.first(where: { $0.id == id }) { return report }
        }
        return nil
    }
}

/// Count-bearing copy of the Crash Reports screen, singular for one.
enum CrashCopy {
    static func trashPrompt(count: Int, appName: String) -> String {
        count == 1
            ? "Move 1 crash report of \(appName) to the Trash?"
            : "Move \(count) crash reports of \(appName) to the Trash?"
    }

    static func trashFailures(_ count: Int) -> String {
        count == 1
            ? "1 report couldn't be moved to the Trash."
            : "\(count) reports couldn't be moved to the Trash."
    }
}
