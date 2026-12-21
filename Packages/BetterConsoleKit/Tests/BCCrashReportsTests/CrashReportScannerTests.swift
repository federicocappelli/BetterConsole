import Foundation
import Testing
@testable import BCCrashReports

@Suite struct CrashReportScannerTests {
    private static func makeFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("CrashReportScannerTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static func headerLine(bugType: String = "309", incident: String) -> String {
        """
        {"bug_type":"\(bugType)","app_name":"ExampleApp","bundleID":"com.example.app",\
        "app_version":"1.0","build_version":"7","incident_id":"\(incident)",\
        "timestamp":"2026-12-21 12:57:22.00 +0000"}
        """
    }

    private static func write(_ text: String, to url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    @Test func findsCrashesInFolderAndRetired() throws {
        let folder = try Self.makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let body = "\n{\"crash\":true}\n"
        try Self.write(Self.headerLine(incident: "AAAA-1") + body, to: folder.appendingPathComponent("a.ips"))
        try Self.write(
            Self.headerLine(incident: "AAAA-2") + body,
            to: folder.appendingPathComponent("Retired/b.IPS"))
        try Self.write(
            Self.headerLine(bugType: "288", incident: "AAAA-3") + body,
            to: folder.appendingPathComponent("hang.ips"))
        try Self.write("diag", to: folder.appendingPathComponent("c.diag"))
        try Self.write("text", to: folder.appendingPathComponent("d.txt"))

        let reports = CrashReportScanner(folder: folder).scan()
        #expect(Set(reports.map(\.id)) == ["AAAA-1", "AAAA-2"])
    }

    @Test func missingFolderIsEmpty() {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("CrashReportScannerTests-missing-\(UUID().uuidString)")
        #expect(CrashReportScanner(folder: folder).scan().isEmpty)
    }

    @Test func halfWrittenFileAppearsOnceComplete() throws {
        let folder = try Self.makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("a.ips")
        let scanner = CrashReportScanner(folder: folder)

        try Self.write("{\"bug_type\":\"30", to: file)
        #expect(scanner.scan().isEmpty)

        try Self.write(Self.headerLine(incident: "AAAA-1") + "\n{}\n", to: file)
        #expect(scanner.scan().map(\.id) == ["AAAA-1"])
    }

    @Test func deletedFileDisappears() throws {
        let folder = try Self.makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("a.ips")
        try Self.write(Self.headerLine(incident: "AAAA-1") + "\n{}\n", to: file)
        let scanner = CrashReportScanner(folder: folder)
        #expect(scanner.scan().count == 1)

        try FileManager.default.removeItem(at: file)
        #expect(scanner.scan().isEmpty)
    }

    @Test func movedToRetiredKeepsIdentity() throws {
        let folder = try Self.makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("a.ips")
        try Self.write(Self.headerLine(incident: "AAAA-1") + "\n{}\n", to: file)
        let scanner = CrashReportScanner(folder: folder)
        #expect(scanner.scan().count == 1)

        let retired = folder.appendingPathComponent("Retired", isDirectory: true)
        try FileManager.default.createDirectory(at: retired, withIntermediateDirectories: true)
        let moved = retired.appendingPathComponent("a.ips")
        try FileManager.default.moveItem(at: file, to: moved)

        let reports = scanner.scan()
        #expect(reports.count == 1)
        #expect(reports.first?.id == "AAAA-1")
        #expect(reports.first?.url.deletingLastPathComponent().lastPathComponent == "Retired")
    }

    @Test func sameIncidentInFolderAndRetiredIsOneReportFromTheFolder() throws {
        let folder = try Self.makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let text = Self.headerLine(incident: "AAAA-1") + "\n{}\n"
        try Self.write(text, to: folder.appendingPathComponent("Retired/a.ips"))
        try Self.write(text, to: folder.appendingPathComponent("z.ips"))

        let reports = CrashReportScanner(folder: folder).scan()
        #expect(reports.map(\.id) == ["AAAA-1"])
        #expect(reports.first?.url.lastPathComponent == "z.ips")
    }

    @Test func copiedReportIsOneReportKeepingTheFirstByName() throws {
        let folder = try Self.makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let text = Self.headerLine(incident: "AAAA-1") + "\n{}\n"
        try Self.write(text, to: folder.appendingPathComponent("x copy.ips"))
        try Self.write(text, to: folder.appendingPathComponent("x.ips"))
        try Self.write(Self.headerLine(incident: "AAAA-2") + "\n{}\n", to: folder.appendingPathComponent("y.ips"))

        let reports = CrashReportScanner(folder: folder).scan()
        #expect(reports.map(\.id).sorted() == ["AAAA-1", "AAAA-2"])
        #expect(reports.first { $0.id == "AAAA-1" }?.url.lastPathComponent == "x copy.ips")
    }
}
