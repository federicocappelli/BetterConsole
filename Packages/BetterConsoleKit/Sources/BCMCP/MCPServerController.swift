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
    /// The server whose start is under way, so a newer `apply` can stop it (or keep it when
    /// the settings are the same).
    @ObservationIgnored private var starting: (http: MCPHTTPServer, port: UInt16, token: String)?
    /// Bumped by every `apply`, so a start that finishes after a newer `apply` is undone.
    @ObservationIgnored private var generation = 0

    /// The listening server, for tests.
    var currentServer: MCPHTTPServer? { running?.http }

    /// A listener that died after starting: show it, and forget it so the next `apply`
    /// starts a new one.
    private func listenerFailed(_ http: MCPHTTPServer, message: String) {
        guard running?.http === http else { return }
        running = nil
        status = .failed(message)
    }

    public init(makeServer: @escaping @MainActor () -> MCPServer) {
        self.makeServer = makeServer
    }

    /// Makes the server match the settings: stops it, starts it, or restarts it on a new port
    /// or token. Applying the settings it already runs with changes nothing.
    public func apply(enabled: Bool, port: UInt16, token: String) async {
        if enabled, let r = running ?? starting, r.port == port, r.token == token { return }
        generation += 1
        let mine = generation
        running?.http.stop()
        starting?.http.stop()
        running = nil
        starting = nil
        status = .off
        guard enabled else { return }
        let handler = MCPHTTPHandler(server: makeServer(), token: token, port: port)
        let gate = handler.gate
        let failed = FailedServer()
        let http = MCPHTTPServer(
            port: port, gate: { gate.check($0) },
            respond: { request in await handler.respond(to: request) },
            onFailure: { message in
                Task { @MainActor [weak self] in
                    guard let self, let server = failed.server else { return }
                    self.listenerFailed(server, message: message)
                }
            })
        failed.server = http
        starting = (http, port, token)
        do {
            try await Self.start(http, isCurrent: { [weak self] in self?.generation == mine })
        } catch {
            guard mine == generation else { return }
            starting = nil
            status = .failed((error as? MCPHTTPServerError)?.description ?? error.localizedDescription)
            return
        }
        guard mine == generation else {
            http.stop()
            return
        }
        starting = nil
        running = (http, port, token)
        status = .listening(port: port)
    }

    /// Starts `http`, retrying for up to a second while its port is still held by a listener
    /// this controller just stopped (quick off/on, a port changed back).
    private static func start(_ http: MCPHTTPServer, isCurrent: @MainActor () -> Bool) async throws {
        var attempts = 0
        while true {
            do {
                return try await http.start()
            } catch MCPHTTPServerError.portInUse(let port) {
                attempts += 1
                guard attempts < 10, isCurrent() else { throw MCPHTTPServerError.portInUse(port) }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }
}

/// Lets a server's failure callback name the server it came from.
private final class FailedServer: @unchecked Sendable {
    // Written once on the main actor before the server starts, read after.
    var server: MCPHTTPServer?
}
