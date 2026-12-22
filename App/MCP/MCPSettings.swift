import Foundation
import Security

/// The MCP server's preferences: on/off (default off), port and bearer token.
struct MCPSettings {
    static let enabledKey = "mcpEnabled"
    static let portKey = "mcpPort"
    static let tokenKey = "mcpToken"
    static let defaultPort = 47823
    /// Unprivileged ports only.
    static let portRange = 1024...65_535

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var isEnabled: Bool {
        get { defaults.bool(forKey: Self.enabledKey) }
        nonmutating set { defaults.set(newValue, forKey: Self.enabledKey) }
    }

    /// The stored port, or the default when none (or an invalid one) is stored.
    var port: Int {
        get {
            let stored = defaults.integer(forKey: Self.portKey)
            return Self.portRange.contains(stored) ? stored : Self.defaultPort
        }
        nonmutating set { defaults.set(newValue, forKey: Self.portKey) }
    }

    /// Created and stored on first use.
    var token: String {
        if let stored = defaults.string(forKey: Self.tokenKey), !stored.isEmpty { return stored }
        let token = Self.newToken()
        defaults.set(token, forKey: Self.tokenKey)
        return token
    }

    /// Replaces the token; clients holding the old one are refused from now on.
    mutating func regenerateToken() {
        defaults.set(Self.newToken(), forKey: Self.tokenKey)
    }

    /// 32 random bytes, base64url without padding.
    static func newToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        precondition(status == errSecSuccess, "No random bytes for the MCP token")
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// The port typed in Settings, or nil when it isn't a whole number in `portRange`.
    static func validPort(from text: String) -> Int? {
        guard let n = Int(text.trimmingCharacters(in: .whitespaces)), portRange.contains(n) else { return nil }
        return n
    }

    static func claudeCommand(port: Int, token: String) -> String {
        #"claude mcp add --transport http betterconsole http://127.0.0.1:\#(port)/mcp --header "Authorization: Bearer \#(token)""#
    }
}
