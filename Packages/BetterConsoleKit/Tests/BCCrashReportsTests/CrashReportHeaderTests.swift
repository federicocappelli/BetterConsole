import Foundation
import Testing
@testable import BCCrashReports

@Suite struct CrashReportHeaderTests {
    private static func data(_ text: String) -> Data { Data(text.utf8) }

    @Test func parsesCrashHeader() throws {
        let first = #"{"app_name":"SendToKindle","timestamp":"2026-12-21 12:57:22.00 +0000","app_version":"1.1","build_version":"1.1.1.255","bundleID":"com.amazon.SendToKindle","bug_type":"309","name":"SendToKindle","incident_id":"4D7E3613-539B-4D02-A27C-F6E1A1B2C3D4"}"#
        let header = try #require(CrashReportHeader.parse(firstLineOf: Self.data(first + "\n{\"uptime\":1}")))
        #expect(header.isCrash)
        #expect(header.appKey == "com.amazon.SendToKindle")
        #expect(header.displayName == "SendToKindle")
        #expect(header.appVersion == "1.1")
        #expect(header.buildVersion == "1.1.1.255")
        #expect(header.incidentID == "4D7E3613-539B-4D02-A27C-F6E1A1B2C3D4")
        #expect(header.timestamp == Date(timeIntervalSince1970: 1797857842))
    }

    @Test func nonCrashBugTypeIsNotACrash() throws {
        let header = try #require(CrashReportHeader.parse(
            firstLineOf: Self.data(#"{"bug_type":"226","timestamp":"2026-12-18 10:29:24.83 +0000"}"#)))
        #expect(!header.isCrash)
    }

    @Test func invalidFirstLineIsNil() {
        #expect(CrashReportHeader.parse(firstLineOf: Self.data("not json\n{}")) == nil)
        #expect(CrashReportHeader.parse(firstLineOf: Self.data(#"{"app_name":"X"}"#)) == nil)
        #expect(CrashReportHeader.parse(firstLineOf: Self.data(#"{"bug_type":"#)) == nil)
        #expect(CrashReportHeader.parse(firstLineOf: Data()) == nil)
    }

    @Test func appKeyFallsBack() {
        var header = CrashReportHeader(bugType: "309")
        #expect(header.appKey == nil)
        header.name = "N"
        #expect(header.appKey == "N")
        header.appName = "A"
        #expect(header.appKey == "A")
        header.bundleID = "b.id"
        #expect(header.appKey == "b.id")
    }

    @Test func timestampVariants() throws {
        let a = try #require(CrashReportHeader.parseTimestamp("2026-12-21 13:57:22.00 +0100"))
        let b = try #require(CrashReportHeader.parseTimestamp("2026-12-21 12:57:22.00 +0000"))
        #expect(a == b)
        #expect(CrashReportHeader.parseTimestamp("2026-12-21 12:57:22 +0000") != nil)
        #expect(CrashReportHeader.parseTimestamp("yesterday") == nil)
    }
}
