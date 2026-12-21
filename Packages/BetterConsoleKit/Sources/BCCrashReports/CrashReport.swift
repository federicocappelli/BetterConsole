import Foundation

/// One crash report file on disk.
public struct CrashReport: Sendable, Equatable, Identifiable {
    /// The incident ID, or the file path when the header has none.
    public var id: String
    public var url: URL
    public var appKey: String
    public var displayName: String
    public var appVersion: String?
    public var buildVersion: String?
    /// The header timestamp, or the file modification date when the header has none.
    public var date: Date

    /// Nil unless `header` describes a crash and names an app.
    public init?(header: CrashReportHeader, url: URL, modificationDate: Date) {
        guard header.isCrash, let appKey = header.appKey else { return nil }
        self.id = header.incidentID ?? url.path
        self.url = url
        self.appKey = appKey
        self.displayName = header.displayName ?? appKey
        self.appVersion = header.appVersion
        self.buildVersion = header.buildVersion
        self.date = header.timestamp ?? modificationDate
    }
}

/// All crash reports of one app.
public struct CrashApp: Sendable, Equatable, Identifiable {
    /// The app key (bundle ID, else app name).
    public var id: String
    /// Taken from the newest report.
    public var displayName: String
    /// Newest first.
    public var reports: [CrashReport]

    public var lastCrash: Date { reports.first?.date ?? .distantPast }
    public var count: Int { reports.count }
}

public enum CrashGrouping {
    /// One app per appKey, apps sorted by lastCrash newest first; equal dates by displayName.
    public static func group(_ reports: [CrashReport]) -> [CrashApp] {
        Dictionary(grouping: reports, by: \.appKey)
            .map { key, group -> CrashApp in
                let sorted = group.sorted { $0.date != $1.date ? $0.date > $1.date : $0.id < $1.id }
                return CrashApp(id: key, displayName: sorted[0].displayName, reports: sorted)
            }
            .sorted {
                if $0.lastCrash != $1.lastCrash { return $0.lastCrash > $1.lastCrash }
                let byName = $0.displayName.localizedStandardCompare($1.displayName)
                if byName != .orderedSame { return byName == .orderedAscending }
                return $0.id < $1.id
            }
    }
}
