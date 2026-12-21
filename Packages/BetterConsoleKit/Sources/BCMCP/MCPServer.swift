import Foundation
import BCModel

/// The MCP protocol over JSON-RPC 2.0, transport-free: one message in, one response out.
/// Handles `initialize`, `ping`, `tools/list` and `tools/call`; notifications get no response.
@MainActor
public final class MCPServer {
    /// Newest first; the first is answered when a client asks for one not listed.
    public static let supportedProtocolVersions = ["2025-06-18", "2025-03-26", "2024-11-05"]

    private let name: String
    private let version: String
    private let instructions: String
    private let tools: [MCPTool]

    public init(name: String, version: String, instructions: String, tools: [MCPTool]) {
        self.name = name
        self.version = version
        self.instructions = instructions
        self.tools = tools
    }

    /// The response to `body`, or nil when it is a notification (no `id`).
    public func handle(_ body: Data) async -> Data? {
        guard let message = try? JSONDecoder().decode(JSONValue.self, from: body) else {
            return Self.error(id: .null, code: -32700, message: "Parse error")
        }
        guard case .object(let request) = message else {
            // Batches were removed from MCP (2025-06-18).
            return Self.error(id: .null, code: -32600, message: "Invalid request: expected one JSON-RPC object")
        }
        let id = request["id"]
        guard case .string(let method)? = request["method"] else {
            guard let id else { return nil }  // a response from the client: nothing to answer
            return Self.error(id: id, code: -32600, message: "Invalid request: no method")
        }
        guard let id else { return nil }  // notification
        var params: [String: JSONValue] = [:]
        if case .object(let p)? = request["params"] { params = p }

        switch method {
        case "initialize":
            return Self.result(id: id, initializeResult(params))
        case "ping":
            return Self.result(id: id, .object([:]))
        case "tools/list":
            return Self.result(id: id, .object(["tools": .array(tools.map(Self.listing))]))
        case "tools/call":
            guard case .string(let toolName)? = params["name"],
                let tool = tools.first(where: { $0.name == toolName })
            else {
                return Self.error(id: id, code: -32602, message: "Unknown tool")
            }
            var arguments: [String: JSONValue] = [:]
            if case .object(let a)? = params["arguments"] { arguments = a }
            let r = await tool.handler(arguments)
            return Self.result(id: id, .object([
                "content": .array([.object(["type": .string("text"), "text": .string(r.text)])]),
                "isError": .bool(r.isError),
            ]))
        default:
            return Self.error(id: id, code: -32601, message: "Method not found: \(method)")
        }
    }

    private func initializeResult(_ params: [String: JSONValue]) -> JSONValue {
        var version = Self.supportedProtocolVersions[0]
        if case .string(let asked)? = params["protocolVersion"],
            Self.supportedProtocolVersions.contains(asked)
        {
            version = asked
        }
        return .object([
            "protocolVersion": .string(version),
            "capabilities": .object(["tools": .object(["listChanged": .bool(false)])]),
            "serverInfo": .object(["name": .string(name), "version": .string(self.version)]),
            "instructions": .string(instructions),
        ])
    }

    private static func listing(_ tool: MCPTool) -> JSONValue {
        .object([
            "name": .string(tool.name),
            "description": .string(tool.description),
            "inputSchema": tool.inputSchema,
        ])
    }

    private static func result(id: JSONValue, _ result: JSONValue) -> Data {
        MCPJSON.data(.object(["jsonrpc": .string("2.0"), "id": id, "result": result]))
    }

    private static func error(id: JSONValue, code: Int, message: String) -> Data {
        MCPJSON.data(.object([
            "jsonrpc": .string("2.0"), "id": id,
            "error": .object(["code": .number(Double(code)), "message": .string(message)]),
        ]))
    }
}
