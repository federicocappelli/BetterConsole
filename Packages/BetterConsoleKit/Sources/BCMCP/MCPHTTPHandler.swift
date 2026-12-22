import Foundation

/// The checks that need only a request's head (path, Host, Origin, token, method), so the
/// listener can refuse a request before reading its body. Nil when the request may go on.
public struct MCPRequestGate: Sendable {
    public static let path = "/mcp"

    private let token: Data
    private let allowedOrigins: Set<String>
    private let allowedHosts: Set<String>

    public init(token: String, port: UInt16) {
        self.token = Data(token.utf8)
        allowedOrigins = ["http://127.0.0.1:\(port)", "http://localhost:\(port)"]
        allowedHosts = ["127.0.0.1:\(port)", "localhost:\(port)"]
    }

    public func check(_ request: HTTPRequest) -> HTTPResponse? {
        guard request.path == Self.path else { return Self.plain(404, "Not found") }
        // Host and Origin: against DNS rebinding (a web page on another name resolving here).
        guard let host = request.headers["host"] else { return Self.plain(400, "Missing Host header") }
        guard allowedHosts.contains(host.lowercased()) else { return Self.plain(403, "Host not allowed") }
        if let origin = request.headers["origin"], !allowedOrigins.contains(origin.lowercased()) {
            return Self.plain(403, "Origin not allowed")
        }
        guard authorized(request.headers["authorization"]) else {
            var r = Self.plain(401, "Missing or wrong token")
            r.headers["WWW-Authenticate"] = "Bearer"
            return r
        }
        guard request.method == "POST" else {
            var r = Self.plain(405, "Only POST is supported")
            r.headers["Allow"] = "POST"
            return r
        }
        return nil
    }

    /// The scheme in any case (RFC 9110); the token compared in constant time.
    private func authorized(_ header: String?) -> Bool {
        guard let header else { return false }
        let parts = header.split(separator: " ", maxSplits: 1)
        guard parts.count == 2, parts[0].lowercased() == "bearer" else { return false }
        let given = Data(parts[1].trimmingCharacters(in: .whitespaces).utf8)
        guard given.count == token.count else { return false }
        var difference: UInt8 = 0
        for (a, b) in zip(given, token) { difference |= a ^ b }
        return difference == 0
    }

    static func plain(_ status: Int, _ text: String) -> HTTPResponse {
        HTTPResponse(status: status, headers: ["Content-Type": "text/plain; charset=utf-8"], body: Data(text.utf8))
    }
}

/// MCP's Streamable HTTP transport, reduced to what a tools-only server needs: `POST /mcp`
/// with one JSON-RPC message, answered with one JSON response.
@MainActor
public final class MCPHTTPHandler {
    public static let path = MCPRequestGate.path

    public let gate: MCPRequestGate
    private let server: MCPServer

    public init(server: MCPServer, token: String, port: UInt16) {
        self.server = server
        gate = MCPRequestGate(token: token, port: port)
    }

    public func respond(to request: HTTPRequest) async -> HTTPResponse {
        if let refusal = gate.check(request) { return refusal }
        guard let body = await server.handle(request.body) else {
            return HTTPResponse(status: 202)
        }
        return HTTPResponse(
            status: 200,
            headers: ["Content-Type": "application/json", "Mcp-Session-Id": Self.sessionID],
            body: body)
    }

    /// Sessions carry no state; one id for the server's lifetime satisfies clients that expect it.
    private static let sessionID = UUID().uuidString
}
