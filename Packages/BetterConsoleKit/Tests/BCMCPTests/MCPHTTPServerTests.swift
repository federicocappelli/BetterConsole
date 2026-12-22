import Foundation
import Testing
@testable import BCMCP

/// A blocking TCP client for poking the listener byte by byte.
final class RawClient {
    private let fd: Int32

    init?(port: UInt16) {
        fd = socket(AF_INET, SOCK_STREAM, 0)
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let ok = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard ok == 0 else { close(fd); return nil }
    }

    deinit { close(fd) }

    func send(_ text: String) {
        let data = Array(text.replacingOccurrences(of: "\n", with: "\r\n").utf8)
        _ = data.withUnsafeBytes { Darwin.send(fd, $0.baseAddress, $0.count, 0) }
    }

    /// What arrives within `timeout`: nil if nothing, "" if the server closed the connection.
    func receive(timeout: TimeInterval = 2) -> String? {
        var tv = timeval(tv_sec: Int(timeout), tv_usec: Int32((timeout - Double(Int(timeout))) * 1_000_000))
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var buffer = [UInt8](repeating: 0, count: 65_536)
        let n = recv(fd, &buffer, buffer.count, 0)
        if n < 0 { return nil }
        return String(decoding: buffer[0..<n], as: UTF8.self)
    }
}

@Suite(.serialized) struct MCPHTTPServerTests {
    private func server(
        port: UInt16, idleTimeout: Duration = .seconds(10), maxConnections: Int = 32
    ) async throws -> MCPHTTPServer {
        let gate = MCPRequestGate(token: "t", port: port)
        let server = MCPHTTPServer(
            port: port, idleTimeout: idleTimeout, maxConnections: maxConnections,
            gate: { gate.check($0) },
            respond: { _ in HTTPResponse(status: 200, body: Data("ok".utf8)) })
        try await server.start()
        return server
    }

    @Test func authIsCheckedBeforeTheBody() async throws {
        let s = try await server(port: 47921)
        defer { s.stop() }
        let c = try #require(RawClient(port: 47921))
        c.send("POST /mcp HTTP/1.1\nHost: 127.0.0.1:47921\nAuthorization: Bearer wrong\nContent-Length: 100000\n\n")
        #expect(c.receive()?.hasPrefix("HTTP/1.1 401") == true)
    }

    @Test func expectContinueIsAnswered() async throws {
        let s = try await server(port: 47922)
        defer { s.stop() }
        let c = try #require(RawClient(port: 47922))
        c.send("POST /mcp HTTP/1.1\nHost: 127.0.0.1:47922\nAuthorization: Bearer t\nContent-Length: 2\nExpect: 100-continue\n\n")
        #expect(c.receive()?.hasPrefix("HTTP/1.1 100 Continue") == true)
        c.send("{}")
        #expect(c.receive()?.hasPrefix("HTTP/1.1 200") == true)
    }

    @Test func idleConnectionIsClosed() async throws {
        let s = try await server(port: 47923, idleTimeout: .milliseconds(300))
        defer { s.stop() }
        let c = try #require(RawClient(port: 47923))
        c.send("POST /mcp HTTP/1.1\n")  // never finishes
        let reply = c.receive(timeout: 3)
        #expect(reply != nil)  // closed (possibly after a 408), not still waiting
        #expect(reply == "" || reply?.hasPrefix("HTTP/1.1 408") == true)
    }

    @Test func connectionsOverTheCapAreRefused() async throws {
        let s = try await server(port: 47924, maxConnections: 2)
        defer { s.stop() }
        let a = try #require(RawClient(port: 47924)), b = try #require(RawClient(port: 47924))
        a.send("POST"); b.send("POST")
        try await Task.sleep(for: .milliseconds(200))
        let c = try #require(RawClient(port: 47924))
        #expect(c.receive()?.hasPrefix("HTTP/1.1 503") == true)
        _ = (a, b)
    }

    @Test func failureAfterStartIsReported() async throws {
        let failures = FailureBox()
        let s = MCPHTTPServer(port: 47925, respond: { _ in HTTPResponse(status: 200) }, onFailure: { failures.add($0) })
        try await s.start()
        defer { s.stop() }
        s.listenerStateChanged(.failed(.posix(.ENETDOWN)))
        #expect(failures.messages.count == 1)
    }
}

final class FailureBox: @unchecked Sendable {
    private let lock = NSLock()
    private var _messages: [String] = []
    var messages: [String] { lock.withLock { _messages } }
    func add(_ m: String) { lock.withLock { _messages.append(m) } }
}
