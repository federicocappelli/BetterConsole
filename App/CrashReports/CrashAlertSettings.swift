import Foundation
import Observation

/// The apps whose new crashes post a notification, by app key. Kept in `UserDefaults`, so
/// an alert survives relaunches and stays on after all of its app's reports are gone.
@MainActor
@Observable
final class CrashAlertSettings {
    static let defaultsKey = "crashAlertApps"

    private(set) var apps: Set<String>
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        apps = Set(defaults.stringArray(forKey: Self.defaultsKey) ?? [])
    }

    func isOn(_ appKey: String) -> Bool { apps.contains(appKey) }

    func set(_ appKey: String, on: Bool) {
        if on { apps.insert(appKey) } else { apps.remove(appKey) }
        defaults.set(apps.sorted(), forKey: Self.defaultsKey)
    }
}
