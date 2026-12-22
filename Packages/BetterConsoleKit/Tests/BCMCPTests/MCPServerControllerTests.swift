import Foundation
import Testing
import BCModel
@testable import BCMCP

/// The listener over real loopback sockets, through every on/off transition.
@MainActor @Suite(.serialized) struct MCPServerControllerTests {
    @MainActor final class Box { var cancelledAfterSleep: Bool?; init() {} }
    private static let box = Box()

    private static let slow = MCPTool(name: "slow", description: "", inputSchema: .object([:])) { _ in
        try? await Task.sleep(for: .seconds(1))
        box.cancelledAfterSleep = Task.isCancelled
        return .ok(.object([:]))
    }

    private func controller() -> MCPServerController {
        MCPServerController {
            MCPServer(name: "BetterConsole", version: "1", instructions: "", tools: [Self.slow])
        }
    }

    enum Outcome: Equatable { case status(Int), refused, failed }

    /// POSTs a ping (or `body`) to `port` with `token`.
    nonisolated private func post(
        port: UInt16, token: String, host: String = "127.0.0.1",
        body: String = #"{"jsonrpc":"2.0","id":1,"method":"ping"}"#
    ) async -> Outcome {
        var request = URLRequest(url: URL(string: "http://\(host):\(port)/mcp")!)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(body.utf8)
        request.timeoutInterval = 5
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        do {
            let (_, response) = try await session.data(for: request)
            return .status((response as! HTTPURLResponse).statusCode)
        } catch let error as URLError where error.code == .cannotConnectToHost {
            return .refused
        } catch {
            return .failed
        }
    }

    @Test func offFromStartListensNowhere() async {
        let c = controller()
        await c.apply(enabled: false, port: 47901, token: "t")
        #expect(c.status == .off)
        #expect(await post(port: 47901, token: "t") == .refused)
    }

    @Test func onFromStartServesRequests() async {
        let c = controller()
        await c.apply(enabled: true, port: 47902, token: "t")
        #expect(c.status == .listening(port: 47902))
        #expect(await post(port: 47902, token: "t") == .status(200))
        #expect(await post(port: 47902, token: "t", body: #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"slow"}}"#) == .status(200))
        await c.apply(enabled: false, port: 47902, token: "t")
    }

    @Test func onOffOnInOneController() async {
        let c = controller()
        await c.apply(enabled: true, port: 47903, token: "t")
        #expect(await post(port: 47903, token: "t") == .status(200))
        await c.apply(enabled: false, port: 47903, token: "t")
        #expect(c.status == .off)
        #expect(await post(port: 47903, token: "t") == .refused)
        await c.apply(enabled: true, port: 47903, token: "t")
        #expect(c.status == .listening(port: 47903))
        #expect(await post(port: 47903, token: "t") == .status(200))
        await c.apply(enabled: false, port: 47903, token: "t")
    }

    @Test func offOnOff() async {
        let c = controller()
        await c.apply(enabled: false, port: 47904, token: "t")
        await c.apply(enabled: true, port: 47904, token: "t")
        #expect(await post(port: 47904, token: "t") == .status(200))
        await c.apply(enabled: false, port: 47904, token: "t")
        #expect(await post(port: 47904, token: "t") == .refused)
    }

    @Test func applyingTheSameConfigKeepsTheListener() async {
        let c = controller()
        await c.apply(enabled: true, port: 47905, token: "t")
        await c.apply(enabled: true, port: 47905, token: "t")
        #expect(c.status == .listening(port: 47905))
        #expect(await post(port: 47905, token: "t") == .status(200))
        await c.apply(enabled: false, port: 47905, token: "t")
    }

    @Test func tokenChangeWhileOnRejectsOldToken() async {
        let c = controller()
        await c.apply(enabled: true, port: 47906, token: "old")
        await c.apply(enabled: true, port: 47906, token: "new")
        #expect(await post(port: 47906, token: "old") == .status(401))
        #expect(await post(port: 47906, token: "new") == .status(200))
        await c.apply(enabled: false, port: 47906, token: "new")
    }

    @Test func portChangeWhileOn() async {
        let c = controller()
        await c.apply(enabled: true, port: 47907, token: "t")
        await c.apply(enabled: true, port: 47908, token: "t")
        #expect(c.status == .listening(port: 47908))
        #expect(await post(port: 47907, token: "t") == .refused)
        #expect(await post(port: 47908, token: "t") == .status(200))
        await c.apply(enabled: false, port: 47908, token: "t")
    }

    @Test func portInUseThenFreed() async throws {
        let blocker = MCPHTTPServer(port: 47909) { _ in HTTPResponse(status: 200) }
        try await blocker.start()
        let c = controller()
        await c.apply(enabled: true, port: 47909, token: "t")
        guard case .failed(let message) = c.status else { Issue.record("\(c.status)"); return }
        #expect(message.contains("47909"))
        blocker.stop()
        await c.apply(enabled: true, port: 47909, token: "t")
        #expect(c.status == .listening(port: 47909))
        #expect(await post(port: 47909, token: "t") == .status(200))
        await c.apply(enabled: false, port: 47909, token: "t")
    }

    /// Review Focus 5.
    @Test func offWhileToolCallInFlight() async throws {
        let c = controller()
        await c.apply(enabled: true, port: 47910, token: "t")
        let inFlight = Task {
            await post(port: 47910, token: "t", body: #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"slow"}}"#)
        }
        try await Task.sleep(for: .milliseconds(300))
        await c.apply(enabled: false, port: 47910, token: "t")
        #expect(c.status == .off)
        #expect(await inFlight.value != .status(200))
        #expect(await post(port: 47910, token: "t") == .refused)
        try await Task.sleep(for: .seconds(1))  // the tool finishes after the stop: no crash
        #expect(Self.box.cancelledAfterSleep == true)  // and was told to stop
    }

    /// Review finding 1: a second apply while the first start is still under way.
    @Test func concurrentAppliesWithTheSameConfigListen() async {
        let c = controller()
        async let a: Void = c.apply(enabled: true, port: 47912, token: "t")
        async let b: Void = c.apply(enabled: true, port: 47912, token: "t")
        _ = await (a, b)
        #expect(c.status == .listening(port: 47912))
        #expect(await post(port: 47912, token: "t") == .status(200))
        await c.apply(enabled: false, port: 47912, token: "t")
    }

    @Test func quickOnOffOnListens() async {
        let c = controller()
        // Main-actor tasks start in the order they are made, each running to its first await,
        // so the three overlap in this order: on, off, on.
        let a = Task { await c.apply(enabled: true, port: 47913, token: "t") }
        let b = Task { await c.apply(enabled: false, port: 47913, token: "t") }
        let d = Task { await c.apply(enabled: true, port: 47913, token: "t") }
        _ = await (a.value, b.value, d.value)
        #expect(c.status == .listening(port: 47913))
        #expect(await post(port: 47913, token: "t") == .status(200))
        await c.apply(enabled: false, port: 47913, token: "t")
    }

    /// Review minor 6: a listener that dies after starting shows as failed, and applying the
    /// settings again brings it back.
    @Test func failureAfterStartIsShownAndRecoverable() async {
        let c = controller()
        await c.apply(enabled: true, port: 47914, token: "t")
        c.currentServer?.listenerStateChanged(.failed(.posix(.ENETDOWN)))
        #expect(await eventually { if case .failed = c.status { true } else { false } })
        #expect(await post(port: 47914, token: "t") == .refused)
        await c.apply(enabled: true, port: 47914, token: "t")
        #expect(c.status == .listening(port: 47914))
        #expect(await post(port: 47914, token: "t") == .status(200))
        await c.apply(enabled: false, port: 47914, token: "t")
    }

    /// The listener refuses a bad token from the head alone (the gate is wired in).
    @Test func wrongTokenRefusedByTheListener() async {
        let c = controller()
        await c.apply(enabled: true, port: 47915, token: "t")
        #expect(await post(port: 47915, token: "nope") == .status(401))
        await c.apply(enabled: false, port: 47915, token: "t")
    }

    @Test func notReachableFromTheNetwork() async throws {
        let c = controller()
        await c.apply(enabled: true, port: 47911, token: "t")
        defer { Task { await c.apply(enabled: false, port: 47911, token: "t") } }
        guard let lan = Self.nonLoopbackIPv4() else { return }  // no network interface: nothing to check
        #expect(await post(port: 47911, token: "t", host: lan) != .status(200))
    }

    nonisolated static func nonLoopbackIPv4() -> String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return nil }
        defer { freeifaddrs(list) }
        for p in sequence(first: first, next: { $0.pointee.ifa_next }) {
            guard let addr = p.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET),
                (p.pointee.ifa_flags & UInt32(IFF_LOOPBACK)) == 0, (p.pointee.ifa_flags & UInt32(IFF_UP)) != 0
            else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
            return String(cString: host)
        }
        return nil
    }
}
