import Foundation
import Testing

/// Alert settings survive relaunches: each test reads back through a fresh instance on the
/// same defaults suite, as a relaunch would.
@MainActor
@Suite struct CrashAlertSettingsTests {
    let suiteName = "CrashAlertSettingsTests-\(UUID().uuidString)"
    var defaults: UserDefaults { UserDefaults(suiteName: suiteName)! }

    @Test func turnedOnPersists() {
        CrashAlertSettings(defaults: defaults).set("com.a", on: true)
        let reloaded = CrashAlertSettings(defaults: defaults)
        #expect(reloaded.isOn("com.a"))
        #expect(!reloaded.isOn("com.b"))
        defaults.removePersistentDomain(forName: suiteName)
    }

    @Test func onThenOffPersistsOff() {
        let settings = CrashAlertSettings(defaults: defaults)
        settings.set("com.a", on: true)
        settings.set("com.a", on: false)
        #expect(!settings.isOn("com.a"))
        #expect(!CrashAlertSettings(defaults: defaults).isOn("com.a"))
        defaults.removePersistentDomain(forName: suiteName)
    }

    @Test func onOffOnPersistsOn() {
        let settings = CrashAlertSettings(defaults: defaults)
        settings.set("com.a", on: true)
        settings.set("com.a", on: false)
        settings.set("com.a", on: true)
        let reloaded = CrashAlertSettings(defaults: defaults)
        #expect(reloaded.isOn("com.a"))
        #expect(reloaded.apps == ["com.a"])
        defaults.removePersistentDomain(forName: suiteName)
    }

    @Test func startsEmpty() {
        #expect(CrashAlertSettings(defaults: defaults).apps.isEmpty)
    }
}
