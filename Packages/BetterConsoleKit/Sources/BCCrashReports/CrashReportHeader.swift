import Foundation

/// The metadata on the first line of an `.ips` report: a one-line JSON object that precedes
/// the report body.
public struct CrashReportHeader: Sendable, Equatable {
    public var bugType: String
    public var appName: String?
    public var bundleID: String?
    public var name: String?
    public var appVersion: String?
    public var buildVersion: String?
    public var incidentID: String?
    public var timestamp: Date?

    public init(
        bugType: String, appName: String? = nil, bundleID: String? = nil, name: String? = nil,
        appVersion: String? = nil, buildVersion: String? = nil, incidentID: String? = nil,
        timestamp: Date? = nil
    ) {
        self.bugType = bugType
        self.appName = appName
        self.bundleID = bundleID
        self.name = name
        self.appVersion = appVersion
        self.buildVersion = buildVersion
        self.incidentID = incidentID
        self.timestamp = timestamp
    }

    /// Bug type 309 is a crash; other types are hangs, panics, diagnostics, and so on.
    public var isCrash: Bool { bugType == "309" }
    public var appKey: String? { bundleID ?? appName ?? name }
    public var displayName: String? { appName ?? name }

    /// Parses the first line of `data`; nil if it is not a JSON object with "bug_type".
    public static func parse(firstLineOf data: Data) -> CrashReportHeader? {
        let line = data.prefix { $0 != UInt8(ascii: "\n") }
        guard !line.isEmpty,
              let object = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
              let bugType = object["bug_type"] as? String
        else { return nil }
        return CrashReportHeader(
            bugType: bugType,
            appName: object["app_name"] as? String,
            bundleID: object["bundleID"] as? String,
            name: object["name"] as? String,
            appVersion: object["app_version"] as? String,
            buildVersion: object["build_version"] as? String,
            incidentID: object["incident_id"] as? String,
            timestamp: (object["timestamp"] as? String).flatMap(parseTimestamp))
    }

    /// Parses `2026-12-21 12:57:22.00 +0000` (fraction optional).
    public static func parseTimestamp(_ text: String) -> Date? {
        for format in ["yyyy-MM-dd HH:mm:ss.SS Z", "yyyy-MM-dd HH:mm:ss Z"] {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = format
            if let date = formatter.date(from: text) { return date }
        }
        return nil
    }
}
