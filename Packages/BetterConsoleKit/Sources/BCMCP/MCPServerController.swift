import Foundation
import Observation

/// Turns the loopback MCP server on and off as Settings change: the only owner of the
/// listener.
@MainActor @Observable
public final class MCPServerController {
    public enum Status: Equatable, Sendable {
        case off
        case listening(port: UInt16)
        case failed(String)
    }

    public private(set) var status: Status = .off
    @ObservationIgnored private let makeServer: @MainActor () -> MCPServer
    @ObservationIgnored private var running: (http: MCPHTTPServer, port: UInt16, token: String)?
    /// Bumped by every `apply`, so a start that finishes after a newer `apply` is undone.
    @ObservationIgnored private var generation = 0

    public init(makeServer: @escaping @MainActor () -> MCPServer) {
        self.makeServer = makeServer
    }

    /// Makes the server match the settings: stops it, starts it, or restarts it on a new port
    /// or token. Applying the settings it already runs with changes nothing.
    public func apply(enabled: Bool, port: UInt16, token: String) async {
        if enabled, let r = running, r.port == port, r.token == token { return }
        generation += 1
        let mine = generation
        running?.http.stop()
        running = nil
        status = .off
        guard enabled else { return }
        let handler = MCPHTTPHandler(server: makeServer(), token: token, port: port)
        let http = MCPHTTPServer(port: port) { request in await handler.respond(to: request) }
        do {
            try await http.start()
        } catch {
            guard mine == generation else { return }
            status = .failed((error as? MCPHTTPServerError)?.description ?? error.localizedDescription)
            return
        }
        guard mine == generation else {
            http.stop()
            return
        }
        running = (http, port, token)
        status = .listening(port: port)
    }
}
