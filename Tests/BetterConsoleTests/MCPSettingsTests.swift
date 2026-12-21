import Foundation
import Testing

@MainActor
@Suite struct MCPSettingsTests {
    let suiteName = "MCPSettingsTests-\(UUID().uuidString)"
    var defaults: UserDefaults { UserDefaults(suiteName: suiteName)! }

    @Test func newTokenIs43URLSafeChars() {
        let a = MCPSettings.newToken(), b = MCPSettings.newToken()
        #expect(a.count == 43)
        #expect(a.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") })
        #expect(a != b)
    }

    @Test func claudeCommandFormat() {
        #expect(MCPSettings.claudeCommand(port: 47823, token: "abc")
            == #"claude mcp add --transport http betterconsole http://127.0.0.1:47823/mcp --header "Authorization: Bearer abc""#)
    }

    @Test func offByDefaultWithDefaultPortAndNoToken() {
        let s = MCPSettings(defaults: defaults)
        #expect(!s.isEnabled)
        #expect(s.port == 47823)
        #expect(defaults.string(forKey: MCPSettings.tokenKey) == nil)
        defaults.removePersistentDomain(forName: suiteName)
    }

    /// The token is made on first use and survives a relaunch (a fresh instance).
    @Test func tokenIsCreatedOnceAndPersists() {
        let token = MCPSettings(defaults: defaults).token
        #expect(token.count == 43)
        #expect(MCPSettings(defaults: defaults).token == token)
        defaults.removePersistentDomain(forName: suiteName)
    }

    @Test func regenerateReplacesTheToken() {
        var s = MCPSettings(defaults: defaults)
        let old = s.token
        s.regenerateToken()
        #expect(s.token != old)
        #expect(MCPSettings(defaults: defaults).token == s.token)
        defaults.removePersistentDomain(forName: suiteName)
    }

    @Test func invalidStoredPortFallsBackToDefault() {
        defaults.set(0, forKey: MCPSettings.portKey)
        #expect(MCPSettings(defaults: defaults).port == 47823)
        defaults.set(70_000, forKey: MCPSettings.portKey)
        #expect(MCPSettings(defaults: defaults).port == 47823)
        defaults.set(50_000, forKey: MCPSettings.portKey)
        #expect(MCPSettings(defaults: defaults).port == 50_000)
        defaults.removePersistentDomain(forName: suiteName)
    }

    @Test func enabledPersists() {
        var s = MCPSettings(defaults: defaults)
        s.isEnabled = true
        #expect(MCPSettings(defaults: defaults).isEnabled)
        defaults.removePersistentDomain(forName: suiteName)
    }
}
