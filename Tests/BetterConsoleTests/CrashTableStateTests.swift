import BCCrashReports
import Foundation
import Testing

/// Selection and reveal in the Crash Reports table, keyed by app key and report identity so
/// they survive rescans.
@Suite struct CrashTableStateTests {
    private func report(_ id: String, app: String, at seconds: TimeInterval) -> CrashReport {
        CrashReport(
            header: CrashReportHeader(
                bugType: "309", appName: app, bundleID: "com.\(app)", incidentID: id,
                timestamp: Date(timeIntervalSince1970: seconds)),
            url: URL(fileURLWithPath: "/tmp/\(id).ips"),
            modificationDate: .distantPast)!
    }

    private var apps: [CrashApp] {
        CrashGrouping.group([
            report("a1", app: "A", at: 100), report("a2", app: "A", at: 200),
            report("b1", app: "B", at: 150),
        ])
    }

    @Test func selectedReportIsKeptWhileItExists() {
        #expect(CrashTableState.validSelection(.report("a1"), in: apps) == .report("a1"))
        #expect(CrashTableState.validSelection(.app("com.B"), in: apps) == .app("com.B"))
        #expect(CrashTableState.validSelection(nil, in: apps) == nil)
    }

    @Test func selectionOfAGoneReportOrAppIsCleared() {
        let afterTrash = CrashGrouping.group([report("b1", app: "B", at: 150)])
        #expect(CrashTableState.validSelection(.report("a1"), in: afterTrash) == nil)
        #expect(CrashTableState.validSelection(.app("com.A"), in: afterTrash) == nil)
    }

    @Test func selectedReportResolvesOnlyForReportRows() {
        #expect(CrashTableState.selectedReport(.report("a2"), in: apps)?.id == "a2")
        #expect(CrashTableState.selectedReport(.app("com.A"), in: apps) == nil)
        #expect(CrashTableState.selectedReport(.report("gone"), in: apps) == nil)
        #expect(CrashTableState.selectedReport(nil, in: apps) == nil)
    }

    @Test func revealFindsTheReportsApp() {
        let target = CrashTableState.reveal("b1", in: apps)
        #expect(target?.appID == "com.B")
        #expect(target?.row == .report("b1"))
    }

    /// Cold launch from a notification: the first scan has not landed yet, so the reveal
    /// waits (nil) until the report shows up.
    @Test func revealWaitsUntilTheReportExists() {
        #expect(CrashTableState.reveal("a1", in: []) == nil)
        #expect(CrashTableState.reveal("a1", in: apps)?.appID == "com.A")
    }

    @Test func rowIDsAreTheAppKeyAndTheReportIdentity() {
        #expect(CrashRow.app(apps[0]).id == .app("com.A"))
        #expect(CrashRow.report(apps[0].reports[0]).id == .report("a2"))
    }

    @Test func trashCopyIsSingularForOne() {
        #expect(CrashCopy.trashPrompt(count: 1, appName: "A") == "Move 1 crash report of A to the Trash?")
        #expect(CrashCopy.trashPrompt(count: 3, appName: "A") == "Move 3 crash reports of A to the Trash?")
        #expect(CrashCopy.trashFailures(1) == "1 report couldn't be moved to the Trash.")
        #expect(CrashCopy.trashFailures(2) == "2 reports couldn't be moved to the Trash.")
    }
}
