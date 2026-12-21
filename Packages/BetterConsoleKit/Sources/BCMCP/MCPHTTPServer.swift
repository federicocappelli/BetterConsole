import Foundation
import Network
import Synchronization

public enum MCPHTTPServerError: Error, Equatable, CustomStringConvertible, LocalizedError {
    case portInUse(UInt16)
    case failed(String)

    public var description: String {
        switch self {
        case .portInUse(let port): "Port \(port) is already in use."
        case .failed(let reason): "The server couldn't start: \(reason)"
        }
    }

    public var errorDescription: String? { description }
}

/// A minimal HTTP/1.1 server on 127.0.0.1 only: one request per connection, answered by
/// `respond`, then the connection closes.
public final class MCPHTTPServer: Sendable {
    public let port: UInt16
    private let respond: @Sendable (HTTPRequest) async -> HTTPResponse
    private let queue = DispatchQueue(label: "app.betterconsole.mcp.http")
    private let state = Mutex<State>(State())

    private struct State {
        var listener: NWListener?
        var connections: [ObjectIdentifier: NWConnection] = [:]
        /// Requests being answered, cancelled by `stop()` so a tool call stops with the server.
        var tasks: [UUID: Task<Void, Never>] = [:]
        var stopped = false
    }

    public init(port: UInt16, respond: @escaping @Sendable (HTTPRequest) async -> HTTPResponse) {
        self.port = port
        self.respond = respond
    }

    /// Returns once listening; throws if the port is taken or the listener fails.
    public func start() async throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!)
        parameters.allowLocalEndpointReuse = true
        let listener: NWListener
        do {
            listener = try NWListener(using: parameters)
        } catch {
            throw MCPHTTPServerError.failed(error.localizedDescription)
        }
        state.withLock { $0.listener = listener }
        listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
        let port = self.port
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let once = ResumeOnce(continuation)
            let finish: @Sendable (Error?) -> Void = { once.resume($0) }
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    finish(nil)
                case .failed(let error), .waiting(let error):
                    listener.cancel()
                    if case .posix(.EADDRINUSE) = error {
                        finish(MCPHTTPServerError.portInUse(port))
                    } else {
                        finish(MCPHTTPServerError.failed(error.localizedDescription))
                    }
                case .cancelled:
                    finish(MCPHTTPServerError.failed("stopped"))
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }
    }

    /// Closes the listener and every open connection. Responses still being computed are
    /// dropped.
    public func stop() {
        let (listener, connections, tasks) = state.withLock { s in
            s.stopped = true
            defer { s.listener = nil; s.connections = [:]; s.tasks = [:] }
            return (s.listener, Array(s.connections.values), Array(s.tasks.values))
        }
        listener?.cancel()
        for c in connections { c.cancel() }
        for t in tasks { t.cancel() }
    }

    private func accept(_ connection: NWConnection) {
        let id = ObjectIdentifier(connection)
        let accepted = state.withLock { s in
            guard !s.stopped else { return false }
            s.connections[id] = connection
            return true
        }
        guard accepted else { connection.cancel(); return }
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled: self?.state.withLock { _ = $0.connections.removeValue(forKey: id) }
            default: break
            }
        }
        connection.start(queue: queue)
        receive(on: connection, buffer: Data())
    }

    private func receive(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            var buffer = buffer
            if let data { buffer.append(data) }
            switch HTTPRequestParser.parse(buffer) {
            case .incomplete:
                if isComplete || error != nil { connection.cancel() } else { self.receive(on: connection, buffer: buffer) }
            case .invalid(let status):
                self.send(HTTPResponse(status: status), on: connection)
            case .complete(let request):
                let respond = self.respond
                let key = UUID()
                self.state.withLock { s in
                    guard !s.stopped else { return }
                    s.tasks[key] = Task {
                        let response = await respond(request)
                        self.state.withLock { _ = $0.tasks.removeValue(forKey: key) }
                        guard !Task.isCancelled else { return }
                        self.send(response, on: connection)
                    }
                }
            }
        }
    }

    private func send(_ response: HTTPResponse, on connection: NWConnection) {
        connection.send(content: response.serialized(), contentContext: .finalMessage, isComplete: true,
                        completion: .contentProcessed { _ in connection.cancel() })
    }
}

/// Resumes a continuation the first time only (the listener reports several states).
private final class ResumeOnce: Sendable {
    private let continuation: Mutex<CheckedContinuation<Void, Error>?>

    init(_ continuation: CheckedContinuation<Void, Error>) {
        self.continuation = Mutex(continuation)
    }

    func resume(_ error: Error?) {
        guard let c = continuation.withLock({ c in defer { c = nil }; return c }) else { return }
        if let error { c.resume(throwing: error) } else { c.resume() }
    }
}
