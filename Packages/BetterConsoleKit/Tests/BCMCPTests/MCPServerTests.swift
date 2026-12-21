import Foundation
import Testing
import BCModel
@testable import BCMCP

@MainActor @Suite struct MCPServerTests {
    private func server(tools: [MCPTool] = []) -> MCPServer {
        MCPServer(name: "BetterConsole", version: "0.1.0", instructions: "Use the tools.", tools: tools)
    }

    private let echo = MCPTool(
        name: "echo", description: "Echoes its arguments.",
        inputSchema: .object(["type": .string("object")])
    ) { args in .ok(.object(args)) }

    /// Sends `json` and decodes the response object.
    private func send(_ json: String, to s: MCPServer) async throws -> [String: JSONValue]? {
        guard let data = await s.handle(Data(json.utf8)) else { return nil }
        guard case .object(let o) = try JSONDecoder().decode(JSONValue.self, from: data) else {
            Issue.record("not an object"); return nil
        }
        return o
    }

    private func result(_ o: [String: JSONValue]?) -> [String: JSONValue]? {
        if case .object(let r)? = o?["result"] { return r }
        return nil
    }

    private func errorCode(_ o: [String: JSONValue]?) -> Double? {
        if case .object(let e)? = o?["error"], case .number(let c)? = e["code"] { return c }
        return nil
    }

    @Test func initializeEchoesSupportedVersion() async throws {
        let o = try await send(
            #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-03-26","capabilities":{},"clientInfo":{"name":"t","version":"1"}}}"#,
            to: server())
        #expect(o?["id"] == .number(1))
        let r = result(o)
        #expect(r?["protocolVersion"] == .string("2025-03-26"))
        guard case .object(let caps)? = r?["capabilities"] else { Issue.record("no capabilities"); return }
        #expect(caps["tools"] != nil)
        guard case .object(let info)? = r?["serverInfo"] else { Issue.record("no serverInfo"); return }
        #expect(info["name"] == .string("BetterConsole"))
        #expect(r?["instructions"] == .string("Use the tools."))
    }

    @Test func initializeUnknownVersionGetsLatest() async throws {
        let o = try await send(
            #"{"jsonrpc":"2.0","id":"a","method":"initialize","params":{"protocolVersion":"1999-01-01"}}"#,
            to: server())
        #expect(o?["id"] == .string("a"))
        #expect(result(o)?["protocolVersion"] == .string("2025-06-18"))
    }

    @Test func notificationReturnsNil() async throws {
        #expect(try await send(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#, to: server()) == nil)
    }

    @Test func pingReturnsEmptyResult() async throws {
        let o = try await send(#"{"jsonrpc":"2.0","id":2,"method":"ping"}"#, to: server())
        #expect(result(o) == [:])
    }

    @Test func toolsListHasNamesDescriptionsSchemas() async throws {
        let o = try await send(#"{"jsonrpc":"2.0","id":3,"method":"tools/list"}"#, to: server(tools: [echo]))
        guard case .array(let tools)? = result(o)?["tools"], case .object(let t)? = tools.first else {
            Issue.record("no tools"); return
        }
        #expect(tools.count == 1)
        #expect(t["name"] == .string("echo"))
        #expect(t["description"] == .string("Echoes its arguments."))
        #expect(t["inputSchema"] == .object(["type": .string("object")]))
    }

    @Test func toolsCallRunsHandler() async throws {
        let o = try await send(
            #"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"echo","arguments":{"x":"y"}}}"#,
            to: server(tools: [echo]))
        let r = result(o)
        #expect(r?["isError"] == .bool(false))
        guard case .array(let content)? = r?["content"], case .object(let c)? = content.first else {
            Issue.record("no content"); return
        }
        #expect(c["type"] == .string("text"))
        #expect(c["text"] == .string(#"{"x":"y"}"#))
    }

    @Test func toolErrorIsResultWithIsError() async throws {
        let failing = MCPTool(name: "fail", description: "", inputSchema: .object([:])) { _ in .error("Nope") }
        let o = try await send(
            #"{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"fail"}}"#,
            to: server(tools: [failing]))
        #expect(result(o)?["isError"] == .bool(true))
    }

    @Test func toolsCallUnknownToolIsInvalidParams() async throws {
        let o = try await send(
            #"{"jsonrpc":"2.0","id":6,"method":"tools/call","params":{"name":"nope"}}"#, to: server())
        #expect(errorCode(o) == -32602)
    }

    @Test func unknownMethodIsMethodNotFound() async throws {
        let o = try await send(#"{"jsonrpc":"2.0","id":7,"method":"resources/list"}"#, to: server())
        #expect(errorCode(o) == -32601)
        #expect(o?["id"] == .number(7))
    }

    @Test func malformedJSONIsParseError() async throws {
        let o = try await send("{not json", to: server())
        #expect(errorCode(o) == -32700)
        #expect(o?["id"] == .null)
    }

    @Test func batchArrayIsInvalidRequest() async throws {
        let o = try await send(#"[{"jsonrpc":"2.0","id":1,"method":"ping"}]"#, to: server())
        #expect(errorCode(o) == -32600)
    }
}
