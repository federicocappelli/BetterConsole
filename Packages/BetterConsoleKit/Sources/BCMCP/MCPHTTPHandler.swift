import Foundation

/// MCP's Streamable HTTP transport, reduced to what a tools-only server needs: `POST /mcp`
/// with one JSON-RPC message, answered with one JSON response. Checks the bearer token and,
/// against DNS rebinding, the `Origin` header.
@MainActor
public final class MCPHTTPHandler {
    public static let path = "/mcp"

    private let server: MCPServer
    private let token: Data
    private let allowedOrigins: Set<String>

    public init(server: MCPServer, token: String, port: UInt16) {
        self.server = server
        self.token = Data(token.utf8)
        allowedOrigins = ["http://127.0.0.1:\(port)", "http://localhost:\(port)"]
    }

    public func respond(to request: HTTPRequest) async -> HTTPResponse {
        guard request.path == Self.path else { return Self.plain(404, "Not found") }
        if let origin = request.headers["origin"], !allowedOrigins.contains(origin) {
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

    /// Constant-time comparison of the bearer token.
    private func authorized(_ header: String?) -> Bool {
        guard let header, header.hasPrefix("Bearer ") else { return false }
        let given = Data(header.dropFirst("Bearer ".count).utf8)
        guard given.count == token.count else { return false }
        var difference: UInt8 = 0
        for (a, b) in zip(given, token) { difference |= a ^ b }
        return difference == 0
    }

    private static func plain(_ status: Int, _ text: String) -> HTTPResponse {
        HTTPResponse(status: status, headers: ["Content-Type": "text/plain; charset=utf-8"], body: Data(text.utf8))
    }
}
