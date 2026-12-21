import Foundation
import Testing
@testable import BCCrashReports

@Suite struct NewCrashDetectorTests {
    private static let t = Date(timeIntervalSince1970: 1_800_000_000)
    private static let a: Set<String> = ["com.a"]
    private static let b: Set<String> = ["com.b"]
    private static let none: Set<String> = []

    private static func report(_ key: String, _ incident: String, folder: String = "DiagnosticReports") throws -> CrashReport {
        let header = CrashReportHeader(
            bugType: "309", appName: key, bundleID: key, incidentID: incident, timestamp: t)
        let url = URL(fileURLWithPath: "/tmp/\(folder)/\(incident).ips")
        return try #require(CrashReport(header: header, url: url, modificationDate: t))
    }

    /// What the app announces: the detector's new reports, filtered by the alerts that are on
    /// when the scan result is applied.
    private static func announced(
        _ detector: inout NewCrashDetector, _ reports: [CrashReport], alertedApps: Set<String>
    ) -> [CrashReport] {
        detector.newReports(in: reports).filter { alertedApps.contains($0.appKey) }
    }

    @Test func newReportsAreReturnedWhateverTheAlerts() throws {
        let a1 = try Self.report("com.a", "1"), b1 = try Self.report("com.b", "2")
        var detector = NewCrashDetector()
        #expect(detector.newReports(in: []).isEmpty)
        #expect(detector.newReports(in: [a1, b1]) == [a1, b1])
        #expect(detector.newReports(in: [a1, b1]).isEmpty)
    }

    @Test func launchWithExistingReportsAnnouncesNothing() throws {
        var detector = NewCrashDetector()
        let result = Self.announced(
            &detector, [try Self.report("com.a", "1"), try Self.report("com.a", "2")], alertedApps: Self.a)
        #expect(result.isEmpty)
    }

    @Test func newCrashWithAlertOnIsAnnounced() throws {
        let r1 = try Self.report("com.a", "1"), r2 = try Self.report("com.a", "2")
        var detector = NewCrashDetector()
        _ = Self.announced(&detector, [r1], alertedApps: Self.a)
        #expect(Self.announced(&detector, [r1, r2], alertedApps: Self.a) == [r2])
    }

    @Test func newCrashWithAlertOffIsNot() throws {
        let r1 = try Self.report("com.a", "1"), r2 = try Self.report("com.a", "2")
        var detector = NewCrashDetector()
        _ = Self.announced(&detector, [r1], alertedApps: Self.none)
        #expect(Self.announced(&detector, [r1, r2], alertedApps: Self.none).isEmpty)
    }

    @Test func crashWhileOffIsNeverAnnouncedAfterTurningOn() throws {
        let r1 = try Self.report("com.a", "1"), r2 = try Self.report("com.a", "2")
        let r3 = try Self.report("com.a", "3")
        var detector = NewCrashDetector()
        _ = Self.announced(&detector, [r1], alertedApps: Self.a)
        #expect(Self.announced(&detector, [r1, r2], alertedApps: Self.none).isEmpty)
        #expect(Self.announced(&detector, [r1, r2], alertedApps: Self.a).isEmpty)
        #expect(Self.announced(&detector, [r1, r2, r3], alertedApps: Self.a) == [r3])
    }

    @Test func onOffOnAndOffOnOff() throws {
        let r = try (0..<6).map { try Self.report("com.a", "\($0)") }
        var detector = NewCrashDetector()
        _ = Self.announced(&detector, [r[0]], alertedApps: Self.none)
        // on > off > on
        #expect(Self.announced(&detector, Array(r[0...1]), alertedApps: Self.a) == [r[1]])
        #expect(Self.announced(&detector, Array(r[0...2]), alertedApps: Self.none).isEmpty)
        #expect(Self.announced(&detector, Array(r[0...3]), alertedApps: Self.a) == [r[3]])
        // off > on > off
        var second = NewCrashDetector()
        _ = Self.announced(&second, [r[0]], alertedApps: Self.a)
        #expect(Self.announced(&second, Array(r[0...1]), alertedApps: Self.none).isEmpty)
        #expect(Self.announced(&second, Array(r[0...2]), alertedApps: Self.a) == [r[2]])
        #expect(Self.announced(&second, Array(r[0...3]), alertedApps: Self.none).isEmpty)
    }

    @Test func burstOfThreeIsThreeAnnouncements() throws {
        let r = try (1...3).map { try Self.report("com.a", "\($0)") }
        var detector = NewCrashDetector()
        _ = Self.announced(&detector, [], alertedApps: Self.a)
        #expect(Self.announced(&detector, r, alertedApps: Self.a) == r)
    }

    @Test func movedToRetiredIsNotNew() throws {
        let top = try Self.report("com.a", "1")
        let retired = try Self.report("com.a", "1", folder: "DiagnosticReports/Retired")
        #expect(top.url != retired.url)
        var detector = NewCrashDetector()
        _ = Self.announced(&detector, [top], alertedApps: Self.a)
        #expect(Self.announced(&detector, [retired], alertedApps: Self.a).isEmpty)
    }

    @Test func deletedThenNewIsAnnounced() throws {
        let r1 = try Self.report("com.a", "1"), r2 = try Self.report("com.a", "2")
        var detector = NewCrashDetector()
        _ = Self.announced(&detector, [r1], alertedApps: Self.a)
        #expect(Self.announced(&detector, [], alertedApps: Self.a).isEmpty)
        #expect(Self.announced(&detector, [r2], alertedApps: Self.a) == [r2])
    }

    @Test func onlyAlertedAppsAreAnnounced() throws {
        let a1 = try Self.report("com.a", "1"), b1 = try Self.report("com.b", "2")
        var detector = NewCrashDetector()
        _ = Self.announced(&detector, [], alertedApps: Self.b)
        #expect(Self.announced(&detector, [a1, b1], alertedApps: Self.b) == [b1])
    }

    @Test func halfWrittenThenComplete() throws {
        let r1 = try Self.report("com.a", "1"), r2 = try Self.report("com.a", "2")
        var detector = NewCrashDetector()
        _ = Self.announced(&detector, [r1], alertedApps: Self.a)
        #expect(Self.announced(&detector, [r1], alertedApps: Self.a).isEmpty)
        #expect(Self.announced(&detector, [r1, r2], alertedApps: Self.a) == [r2])
    }
}
