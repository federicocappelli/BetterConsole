import Foundation
import BCModel

/// What a tool call returns: one text block (JSON for results, a sentence for errors).
public struct MCPToolResult: Sendable, Equatable {
    public var text: String
    /// A problem the AI can fix (bad argument, unknown device): reported as a tool result
    /// with `isError`, not as a JSON-RPC error, so the model sees it.
    public var isError: Bool

    public init(text: String, isError: Bool) {
        self.text = text
        self.isError = isError
    }

    /// `json` written compactly with sorted keys.
    public static func ok(_ json: JSONValue) -> MCPToolResult {
        MCPToolResult(text: MCPJSON.string(json), isError: false)
    }

    public static func error(_ message: String) -> MCPToolResult {
        MCPToolResult(text: message, isError: true)
    }
}

/// A tool the server offers: its listing and its handler, which gets the call's arguments.
public struct MCPTool: Sendable {
    public let name: String
    public let description: String
    public let inputSchema: JSONValue
    public let handler: @MainActor @Sendable ([String: JSONValue]) async -> MCPToolResult

    public init(
        name: String, description: String, inputSchema: JSONValue,
        handler: @escaping @MainActor @Sendable ([String: JSONValue]) async -> MCPToolResult
    ) {
        self.name = name
        self.description = description
        self.inputSchema = inputSchema
        self.handler = handler
    }
}

enum MCPJSON {
    static func data(_ value: JSONValue) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(value)) ?? Data("null".utf8)
    }

    static func string(_ value: JSONValue) -> String {
        String(decoding: data(value), as: UTF8.self)
    }
}
