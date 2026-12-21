import BCCrashReports
import Foundation
import os
import UserNotifications

/// Posts one system notification per new crash, and reads clicked notifications back.
@MainActor
final class CrashNotifier {
    nonisolated static let reportIDKey = "reportID"
    nonisolated static let appKeyKey = "appKey"

    private var center: UNUserNotificationCenter { .current() }

    /// Asks for permission the first time; false when denied, now or before.
    func requestAuthorization() async -> Bool {
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            return true
        case .denied:
            return false
        case .notDetermined:
            return (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        @unknown default:
            return false
        }
    }

    /// Title "<App name> crashed", body "<version> (<build>) at <time>". Grouped by app.
    func announce(_ report: CrashReport) {
        let content = UNMutableNotificationContent()
        content.title = "\(report.displayName) crashed"
        content.body = Self.body(for: report)
        content.sound = .default
        content.threadIdentifier = report.appKey
        content.userInfo = [Self.reportIDKey: report.id, Self.appKeyKey: report.appKey]
        let request = UNNotificationRequest(identifier: report.id, content: content, trigger: nil)
        center.add(request) { error in
            if let error {
                crashReportsLog.error("Could not post a crash notification: \(error, privacy: .public)")
            }
        }
    }

    /// The crash report a clicked notification is about, if it is one of ours.
    nonisolated static func reportID(in userInfo: [AnyHashable: Any]) -> CrashReport.ID? {
        userInfo[reportIDKey] as? String
    }

    private static func body(for report: CrashReport) -> String {
        let version = report.appVersion ?? "Unknown version"
        let build = report.buildVersion.map { " (\($0))" } ?? ""
        let time = report.date.formatted(date: .omitted, time: .standard)
        return "\(version)\(build) at \(time)"
    }
}
