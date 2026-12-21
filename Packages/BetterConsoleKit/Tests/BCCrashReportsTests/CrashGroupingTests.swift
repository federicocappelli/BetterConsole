import Foundation
import Testing
@testable import BCCrashReports

@Suite struct CrashGroupingTests {
    private static let t = Date(timeIntervalSince1970: 1_800_000_000)

    private static func report(
        key: String, name: String? = nil, offset: TimeInterval, incident: String? = nil
    ) throws -> CrashReport {
        let header = CrashReportHeader(
            bugType: "309", appName: name ?? key, bundleID: key, incidentID: incident,
            timestamp: t.addingTimeInterval(offset))
        let url = URL(fileURLWithPath: "/tmp/\(key)-\(offset).ips")
        return try #require(CrashReport(header: header, url: url, modificationDate: t))
    }

    @Test func groupsByAppKeyNewestFirst() throws {
        let reports = [
            try Self.report(key: "com.a", offset: 0),
            try Self.report(key: "com.a", offset: 10),
            try Self.report(key: "com.a", offset: 5),
            try Self.report(key: "com.b", offset: 20),
        ]
        let apps = CrashGrouping.group(reports)
        #expect(apps.map(\.id) == ["com.b", "com.a"])
        let a = apps[1]
        #expect(a.reports.map(\.date) == [10, 5, 0].map { Self.t.addingTimeInterval($0) })
        #expect(a.count == 3)
        #expect(a.lastCrash == Self.t.addingTimeInterval(10))
    }

    @Test func sameNameDifferentBundleIDsStaySeparate() throws {
        let apps = CrashGrouping.group([
            try Self.report(key: "com.x.helper", name: "Helper", offset: 0),
            try Self.report(key: "com.y.helper", name: "Helper", offset: 1),
        ])
        #expect(apps.count == 2)
        #expect(apps.allSatisfy { $0.displayName == "Helper" })
    }

    @Test func displayNameComesFromNewestReport() throws {
        let apps = CrashGrouping.group([
            try Self.report(key: "com.a", name: "Old", offset: 0),
            try Self.report(key: "com.a", name: "New", offset: 10),
        ])
        #expect(apps.first?.displayName == "New")
    }

    @Test func nonCrashOrKeylessHeaderMakesNoReport() {
        let url = URL(fileURLWithPath: "/tmp/x.ips")
        let hang = CrashReportHeader(bugType: "226", appName: "A", bundleID: "com.a")
        let keyless = CrashReportHeader(bugType: "309")
        #expect(CrashReport(header: hang, url: url, modificationDate: Self.t) == nil)
        #expect(CrashReport(header: keyless, url: url, modificationDate: Self.t) == nil)
    }

    @Test func identityFallsBackToPath() throws {
        let report = try Self.report(key: "com.a", offset: 0)
        #expect(report.id == report.url.path)
        let withIncident = try Self.report(key: "com.a", offset: 1, incident: "INC-1")
        #expect(withIncident.id == "INC-1")
    }

    @Test func dateFallsBackToModificationDate() throws {
        let header = CrashReportHeader(bugType: "309", bundleID: "com.a")
        let mod = Self.t.addingTimeInterval(99)
        let report = try #require(
            CrashReport(header: header, url: URL(fileURLWithPath: "/tmp/y.ips"), modificationDate: mod))
        #expect(report.date == mod)
    }

    @Test func equalDatesSortDeterministically() throws {
        let reports = try ["c", "a", "b"].map { try Self.report(key: "com.a", offset: 0, incident: $0) }
        #expect(CrashGrouping.group(reports)[0].reports.map(\.id) == ["a", "b", "c"])
        let apps = CrashGrouping.group([
            try Self.report(key: "com.z", name: "Same", offset: 0),
            try Self.report(key: "com.y", name: "Same", offset: 0),
        ])
        #expect(apps.map(\.id) == ["com.y", "com.z"])
    }
}
