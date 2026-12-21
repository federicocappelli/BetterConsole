import Foundation

/// Finds crash reports in a DiagnosticReports folder. Not Sendable-shared: one instance is
/// used from one serial queue/actor at a time.
public final class CrashReportScanner {
    private struct CacheEntry {
        var modificationDate: Date
        var size: Int
        var header: CrashReportHeader?
    }

    private static let headerByteLimit = 65_536

    private let folder: URL
    private var cache: [String: CacheEntry] = [:]

    /// `~/Library/Logs/DiagnosticReports`
    public static var defaultFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/DiagnosticReports", isDirectory: true)
    }

    public init(folder: URL) {
        self.folder = folder
    }

    /// All crash reports in `folder` and `folder/Retired`. Reads at most the first 64 KB of
    /// a file not seen before or whose (modificationDate, size) changed; others come from
    /// the cache. A missing folder gives []. Cache entries for vanished files are dropped.
    /// One report per id: a copy of a report, or the same incident in `Retired` too, keeps
    /// the top-level file, else the first by path.
    public func scan() -> [CrashReport] {
        var reports: [CrashReport] = []
        var seen: Set<String> = []
        var ids: Set<CrashReport.ID> = []
        for directory in [folder, folder.appendingPathComponent("Retired", isDirectory: true)] {
            for url in ipsFiles(in: directory) {
                let key = url.path
                seen.insert(key)
                if let report = report(at: key, url: url), ids.insert(report.id).inserted {
                    reports.append(report)
                }
            }
        }
        cache = cache.filter { seen.contains($0.key) }
        return reports
    }

    private func ipsFiles(in directory: URL) -> [URL] {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        let urls = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: keys)
        return (urls ?? []).filter { $0.pathExtension.lowercased() == "ips" }
            .sorted { $0.path < $1.path }
    }

    private func report(at key: String, url: URL) -> CrashReport? {
        let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        let modified = values?.contentModificationDate ?? .distantPast
        let size = values?.fileSize ?? 0
        let header: CrashReportHeader?
        if let entry = cache[key], entry.modificationDate == modified, entry.size == size {
            header = entry.header
        } else {
            header = readHeader(url)
            cache[key] = CacheEntry(modificationDate: modified, size: size, header: header)
        }
        guard let header else { return nil }
        return CrashReport(header: header, url: url, modificationDate: modified)
    }

    private func readHeader(_ url: URL) -> CrashReportHeader? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: Self.headerByteLimit) else { return nil }
        return CrashReportHeader.parse(firstLineOf: data)
    }
}
