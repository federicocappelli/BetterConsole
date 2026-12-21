import Foundation
import BCFiles
import BCModel
import BCStreaming

extension MCPTools {
    var deviceTools: [MCPTool] {
        let device = Self.stringProperty("A device id from list_devices, e.g. \"local\" for this Mac.")
        return [
            tool(
                "list_devices",
                "Lists the devices BetterConsole knows (this Mac, simulators, iPhones and iPads), with each one's stream state, stored and visible log counts, and the filter applied to it."
            ) { [self] _ in
                .object(["devices": .array(registry.rows.map { deviceJSON($0.id) })])
            },
            tool(
                "start_stream",
                "Starts streaming a device's logs into BetterConsole and shows that device in the app's sidebar. Apply a filter first so the user sees only what matters.",
                properties: ["device": device], required: ["device"]
            ) { [self] args in
                let id = try args.string("device")
                let s = try session(id)
                guard isAvailable(id) else {
                    throw ToolError(message: "Device \"\(s.device.name)\" is not connected.")
                }
                if case .failed = s.state { s.retry() } else { s.start() }
                onDeviceSelected(id)
                return .object(["device": .string(id), "state": .string(Self.stateName(s.state))])
            },
            tool(
                "stop_stream",
                "Stops streaming a device. The logs received so far stay in BetterConsole.",
                properties: ["device": device], required: ["device"]
            ) { [self] args in
                let id = try args.string("device")
                let s = try session(id)
                s.pause()
                return .object(["device": .string(id), "state": .string(Self.stateName(s.state))])
            },
            tool(
                "clear_logs",
                "Deletes every log entry BetterConsole holds for a device. Streaming and the filter are unchanged.",
                properties: ["device": device], required: ["device"]
            ) { [self] args in
                let id = try args.string("device")
                try session(id).clear()
                return .object(["device": .string(id), "cleared": .bool(true)])
            },
            tool(
                "count_matches",
                "Counts how many of a device's stored entries a predicate matches (default: the device's current filter), without returning log text. Use it to check a filter before or after applying it.\n\n" + Self.predicateHelp,
                properties: [
                    "device": device,
                    "predicate": Self.stringProperty("Predicate text to count; omit to use the device's current filter."),
                ],
                required: ["device"]
            ) { [self] args in
                let id = try args.string("device")
                let s = try session(id)
                // A given predicate's links are resolved as the device's own filter is.
                let expression = try args.optionalString("predicate")
                    .map { workspace.resolve(try parse($0), forDevice: id) } ?? s.filter
                try await waitForFilter(s)
                guard let count = await s.countMatches(expression) else {
                    throw ToolError(message: "The count was interrupted; try again.")
                }
                return .object(["matched": .number(Double(count.matched)), "total": .number(Double(count.total))])
            },
            tool(
                "save_logs",
                "Saves the log rows a device currently shows in BetterConsole (with its filter applied) to a .log file and returns the file's path and row count. Read the file to analyse what happened. Typical use: after the user reproduced a problem and the stream was stopped.",
                properties: [
                    "device": device,
                    "path": Self.stringProperty("Absolute path of the file to write (overwritten if it exists). Omit to save into BetterConsole's MCP Exports folder."),
                ],
                required: ["device"]
            ) { [self] args in
                let id = try args.string("device")
                let s = try session(id)
                let path = try args.optionalString("path").map(Self.checkedPath)
                try await waitForFilter(s)
                let snapshot = s.rows.snapshot()
                guard snapshot.count > 0 else {
                    throw ToolError(message: "Nothing to save: the device shows no log rows.")
                }
                guard let pieces = await s.mapEntries(of: snapshot, { BetterConsoleLogFormat.lines(for: $0) })
                else { throw ToolError(message: "The rows changed while saving; try again.") }
                try Self.checkCancelled()
                let target = try path ?? defaultSaveURL(for: s)
                try await Self.write(pieces, to: target)
                return .object(["path": .string(target.path), "rows": .number(Double(snapshot.count))])
            },
        ]
    }

    func deviceJSON(_ id: LogDevice.ID) -> JSONValue {
        let row = registry.rows.first { $0.id == id }
        let s = registry.session(for: id)
        let device = s?.device ?? row?.device
        let state = workspace.state(for: id)
        func optional(_ v: String?) -> JSONValue { v.map(JSONValue.string) ?? .null }
        return .object([
            "id": .string(id),
            "name": .string(device?.name ?? id),
            "kind": .string(device.map { Self.kindName($0.kind) } ?? "unknown"),
            "model": optional(device?.model),
            "osVersion": optional(device?.osVersion),
            "connection": optional(device?.connection.map { $0 == .usb ? "usb" : "wifi" }),
            "available": .bool(row?.isAvailable ?? false),
            "state": .string(s.map { Self.stateName($0.state) } ?? "idle"),
            "storedEntries": .number(Double(s?.store.count ?? 0)),
            "visibleRows": .number(Double(s?.rows.count ?? 0)),
            "filter": .object([
                "name": .string(workspace.displayName(for: id)),
                "edited": .bool(state.isEdited),
                "predicate": .string(predicateText(state.expression)),
            ]),
        ])
    }

    static func kindName(_ kind: LogDevice.Kind) -> String {
        switch kind {
        case .thisMac: "mac"
        case .physical: "physical"
        case .simulator: "simulator"
        case .file: "file"
        }
    }

    static func stateName(_ state: StreamSession.State) -> String {
        switch state {
        case .idle: "idle"
        case .streaming: "streaming"
        case .paused: "paused"
        case .disconnected: "disconnected"
        case .failed(let message): "failed: \(message)"
        case .finished: "finished"
        }
    }

    /// Waits while `session` rescans for a new filter, so counts and saves see what the user
    /// will see.
    func waitForFilter(_ session: StreamSession) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now + filterWaitTimeout
        while session.isFiltering {
            try Self.checkCancelled()
            guard clock.now < deadline else { throw ToolError(message: "Still filtering, try again.") }
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    /// The server was turned off while the call ran: stop before changing anything.
    static func checkCancelled() throws {
        if Task.isCancelled { throw ToolError(message: "Cancelled: the MCP server was turned off.") }
    }

    /// The default file in the export folder, numbered so an earlier save is kept.
    func defaultSaveURL(for session: StreamSession) throws -> URL {
        try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)
        let name = fileName(session.device.name, Date())
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var url = exportDirectory.appendingPathComponent(name)
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = exportDirectory.appendingPathComponent(ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)")
            n += 1
        }
        return url
    }

    /// An absolute path whose folder exists.
    static func checkedPath(_ path: String) throws -> URL {
        guard path.hasPrefix("/") else { throw ToolError(message: "The path must be absolute: \(path)") }
        let url = URL(fileURLWithPath: path)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.deletingLastPathComponent().path, isDirectory: &isDirectory),
            isDirectory.boolValue
        else { throw ToolError(message: "The folder does not exist: \(url.deletingLastPathComponent().path)") }
        return url
    }

    @concurrent
    nonisolated static func write(_ pieces: [String], to url: URL) async throws {
        try BetterConsoleLogFormat.fileData(pieces).write(to: url, options: .atomic)
    }

    /// Every line starting with "- `" holds one example the tests parse.
    static let predicateHelp = """
        Predicates use the syntax of `log stream --predicate` (NSPredicate): comparisons joined with AND, OR, NOT and parentheses. Keys: process, subsystem, category, eventMessage (the message), messageType (default, info, debug, error, fault), processIdentifier, threadIdentifier, sender (library), processImagePath, senderImagePath, eventType, activityIdentifier. Operators: ==, !=, CONTAINS, BEGINSWITH, ENDSWITH, MATCHES (regex); add [c] for case-insensitive. `filter == "Name"` matches what the saved filter "Name" matches. Examples:
        - `process == "MyApp" AND messageType == error`
        - `subsystem BEGINSWITH "com.example" AND eventMessage CONTAINS[c] "timeout"`
        - `(category == "network" OR category == "http") AND NOT eventMessage CONTAINS "heartbeat"`
        """
}
