import Foundation
import BCFilter
import BCModel
import BCStreaming

/// The tools an AI client calls, over the app's real objects: the same registry, library and
/// workspace the UI uses, so every change shows up in the app as if the user had made it.
@MainActor
public final class MCPTools {
    let registry: SessionRegistry
    let library: FilterLibrary
    let workspace: FilterWorkspace
    let exportDirectory: URL
    let fileName: @MainActor (_ deviceName: String, _ date: Date) -> String
    let onDeviceSelected: @MainActor (LogDevice.ID) -> Void
    let filterWaitTimeout: Duration

    /// - Parameters:
    ///   - exportDirectory: where `save_logs` writes when no path is given (created if missing).
    ///   - fileName: the default file name for a device's saved logs.
    ///   - onDeviceSelected: called when a tool acts on a device the user should see.
    ///   - filterWaitTimeout: how long `count_matches` and `save_logs` wait for a rescan.
    public init(
        registry: SessionRegistry, library: FilterLibrary, workspace: FilterWorkspace,
        exportDirectory: URL,
        fileName: @escaping @MainActor (_ deviceName: String, _ date: Date) -> String,
        onDeviceSelected: @escaping @MainActor (LogDevice.ID) -> Void,
        filterWaitTimeout: Duration = .seconds(30)
    ) {
        self.registry = registry
        self.library = library
        self.workspace = workspace
        self.exportDirectory = exportDirectory
        self.fileName = fileName
        self.onDeviceSelected = onDeviceSelected
        self.filterWaitTimeout = filterWaitTimeout
    }

    public var all: [MCPTool] { deviceTools + filterTools }

    // MARK: - Building tools

    /// A problem the AI can fix, returned as a tool error.
    struct ToolError: Error { let message: String }

    func tool(
        _ name: String, _ description: String, properties: [String: JSONValue] = [:],
        required: [String] = [],
        _ body: @escaping @MainActor (Arguments) async throws -> JSONValue
    ) -> MCPTool {
        var schema: [String: JSONValue] = [
            "type": "object", "properties": .object(properties), "additionalProperties": .bool(false),
        ]
        if !required.isEmpty { schema["required"] = .array(required.map(JSONValue.string)) }
        return MCPTool(name: name, description: description, inputSchema: .object(schema)) { args in
            do {
                return .ok(try await body(Arguments(values: args)))
            } catch let e as ToolError {
                return .error(e.message)
            } catch {
                return .error(error.localizedDescription)
            }
        }
    }

    static func stringProperty(_ description: String) -> JSONValue {
        .object(["type": "string", "description": .string(description)])
    }

    struct Arguments {
        let values: [String: JSONValue]

        func string(_ key: String) throws -> String {
            guard let value = optionalString(key) else {
                throw ToolError(message: "Missing argument \"\(key)\".")
            }
            return value
        }

        func optionalString(_ key: String) -> String? {
            if case .string(let s)? = values[key] { return s }
            return nil
        }

        func isNull(_ key: String) -> Bool {
            values[key] == nil || values[key] == .null
        }

        func strings(_ key: String) throws -> [String] {
            guard case .array(let items)? = values[key] else {
                throw ToolError(message: "Missing argument \"\(key)\" (an array of strings).")
            }
            return try items.map {
                guard case .string(let s) = $0 else {
                    throw ToolError(message: "\"\(key)\" must contain only strings.")
                }
                return s
            }
        }
    }

    // MARK: - Shared lookups

    /// A device the registry knows (present or disconnected), by id.
    func session(_ id: String) throws -> StreamSession {
        if id.hasPrefix("file:") {
            throw ToolError(message: "Opened log files are not devices here. Call list_devices for device ids.")
        }
        guard let session = registry.session(for: id) else {
            throw ToolError(message: "Unknown device \"\(id)\". Call list_devices for device ids.")
        }
        return session
    }

    func isAvailable(_ id: String) -> Bool {
        registry.rows.first { $0.id == id }?.isAvailable ?? false
    }

    /// Predicate text to a tree; empty text is no filter. Links name library filters.
    /// `owner`: the filter the predicate will be stored in, to refuse links that would loop.
    func parse(_ text: String, owner: UUID? = nil) throws -> FilterExpression? {
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return nil }
        let filters = library.filters
        let result = PredicateParser.parse(text) { name in
            guard let target = filters.first(where: { $0.name.lowercased() == name.lowercased() })
            else { return .notFound }
            return FilterLinks.wouldLoop(linking: target.id, from: owner, in: filters)
                ? .wouldLoop : .found(target.id)
        }
        switch result {
        case .success(let expression):
            return expression
        case .failure(let error):
            let position = text.utf16.distance(from: text.startIndex, to: error.range.lowerBound) + 1
            throw ToolError(message: "Predicate error at character \(position): \(error.message)")
        }
    }

    func predicateText(_ expression: FilterExpression?) -> String {
        guard expression != nil else { return "" }
        return PredicateWriter.write(expression) { [library] in library.filter(id: $0)?.name }.text
    }
}
