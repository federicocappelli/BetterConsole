import Foundation

/// Finds the crash reports that are new since the last scan. It remembers every report ID it
/// has seen, so a report is new at most once; whether it is announced is the caller's choice
/// (by the app's alert at that moment), so a crash seen while the alert was off is never
/// announced later.
public struct NewCrashDetector: Sendable {
    private var seenIDs: Set<String> = []
    private var hasBaseline = false

    public init() {}

    /// The reports never seen before: on the first call none (it only records what exists);
    /// afterwards each report whose id was never seen before. Every id passed is recorded.
    public mutating func newReports(in reports: [CrashReport]) -> [CrashReport] {
        defer { hasBaseline = true }
        var new: [CrashReport] = []
        for report in reports where seenIDs.insert(report.id).inserted {
            if hasBaseline { new.append(report) }
        }
        return new
    }
}
