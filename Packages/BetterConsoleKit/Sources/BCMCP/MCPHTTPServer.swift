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
/// `respond`, then the connection closes. `gate` sees each request's head first and can refuse
/// it before the body is read. Connections that don't deliver a request within `idleTimeout`
/// are closed, and at most `maxConnections` are open at once.
public final class MCPHTTPServer: Sendable {
    public let port: UInt16
    private let idleTimeout: Duration
    private let maxConnections: Int
    private let gate: @Sendable (HTTPRequest) -> HTTPResponse?
    private let respond: @Sendable (HTTPRequest) async -> HTTPResponse
    private let onFailure: @Sendable (String) -> Void
    private let queue = DispatchQueue(label: "app.betterconsole.mcp.http")
    private let state = Mutex<State>(State())

    private struct State {
        var listener: NWListener?
        var connections: [ObjectIdentifier: NWConnection] = [:]
        /// Connections whose request has been read in full (the idle timer leaves them be).
        var answered: Set<ObjectIdentifier> = []
        /// True once `start` has returned: later failures go to `onFailure`.
        var ready = false
        /// Requests being answered, cancelled by `stop()` so a tool call stops with the server.
        var tasks: [UUID: Task<Void, Never>] = [:]
        var stopped = false
    }

    public init(
        port: UInt16, idleTimeout: Duration = .seconds(10), maxConnections: Int = 32,
        gate: @escaping @Sendable (HTTPRequest) -> HTTPResponse? = { _ in nil },
        respond: @escaping @Sendable (HTTPRequest) async -> HTTPResponse,
        onFailure: @escaping @Sendable (String) -> Void = { _ in }
    ) {
        self.port = port
        self.idleTimeout = idleTimeout
        self.maxConnections = maxConnections
        self.gate = gate
        self.respond = respond
        self.onFailure = onFailure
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
            let startFinish = finish
            listener.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                if self.state.withLock({ $0.ready }) {
                    self.listenerStateChanged(state)
                    return
                }
                switch state {
                case .ready:
                    self.state.withLock { $0.ready = true }
                    startFinish(nil)
                case .failed(let error), .waiting(let error):
                    listener.cancel()
                    if case .posix(.EADDRINUSE) = error {
                        startFinish(MCPHTTPServerError.portInUse(port))
                    } else {
                        startFinish(MCPHTTPServerError.failed(error.localizedDescription))
                    }
                case .cancelled:
                    startFinish(MCPHTTPServerError.failed("stopped"))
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

    /// After `start`: a listener that fails or is cancelled by the system is reported once.
    func listenerStateChanged(_ state: NWListener.State) {
        let message: String
        switch state {
        case .failed(let error), .waiting(let error): message = error.localizedDescription
        default: return
        }
        let report = self.state.withLock { s in
            guard !s.stopped else { return false }
            s.stopped = true
            return true
        }
        guard report else { return }
        stop()
        onFailure("The server stopped: \(message)")
    }

    private func accept(_ connection: NWConnection) {
        let id = ObjectIdentifier(connection)
        enum Admission { case stopped, full, accepted }
        let admission = state.withLock { s -> Admission in
            guard !s.stopped else { return .stopped }
            guard s.connections.count < maxConnections else { return .full }
            s.connections[id] = connection
            return .accepted
        }
        switch admission {
        case .stopped:
            connection.cancel()
            return
        case .full:
            connection.start(queue: queue)
            send(HTTPResponse(status: 503), on: connection)
            return
        case .accepted:
            break
        }
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled:
                self?.state.withLock {
                    _ = $0.connections.removeValue(forKey: id)
                    $0.answered.remove(id)
                }
            default: break
            }
        }
        connection.start(queue: queue)
        let timeout = idleTimeout.components
        let seconds = Double(timeout.seconds) + Double(timeout.attoseconds) / 1e18
        queue.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self else { return }
            let idle = self.state.withLock { $0.connections[id] != nil && !$0.answered.contains(id) }
            if idle { self.send(HTTPResponse(status: 408), on: connection) }
        }
        receive(on: connection, buffer: Data(), headChecked: false)
    }

    private func receive(on connection: NWConnection, buffer: Data, headChecked: Bool) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            var buffer = buffer
            if let data { buffer.append(data) }
            var headChecked = headChecked
            if !headChecked, case .head(let head, let length) = HTTPRequestParser.parseHead(buffer) {
                headChecked = true
                if let refusal = self.gate(head) {
                    self.markAnswered(connection)
                    self.send(refusal, on: connection)
                    return
                }
                let headEnd = buffer.range(of: Data("\r\n\r\n".utf8))!.upperBound
                if head.headers["expect"]?.lowercased() == "100-continue", buffer.endIndex - headEnd < length {
                    connection.send(content: Data("HTTP/1.1 100 Continue\r\n\r\n".utf8), completion: .idempotent)
                }
            }
            switch HTTPRequestParser.parse(buffer) {
            case .incomplete:
                if isComplete || error != nil {
                    connection.cancel()
                } else {
                    self.receive(on: connection, buffer: buffer, headChecked: headChecked)
                }
            case .invalid(let status):
                self.markAnswered(connection)
                self.send(HTTPResponse(status: status), on: connection)
            case .complete(let request):
                self.markAnswered(connection)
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

    private func markAnswered(_ connection: NWConnection) {
        state.withLock { _ = $0.answered.insert(ObjectIdentifier(connection)) }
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
