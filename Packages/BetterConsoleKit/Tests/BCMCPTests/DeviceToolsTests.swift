import Foundation
import Testing
import BCFiles
import BCFilter
import BCModel
import BCStore
import BCStreaming
@testable import BCMCP

/// The real registry, library and workspace behind the tools, with a fake device discovery and
/// transport.
@MainActor
final class ToolRig {
    let transport = FakeTransport()
    let discovery = FakeDiscovery()
    let registry: SessionRegistry
    let library: FilterLibrary
    let workspace: FilterWorkspace
    let exportDirectory: URL
    var selected: [String] = []
    private(set) var tools: MCPTools!
    private let runTask: Task<Void, Never>

    init(filterWaitTimeout: Duration = .seconds(30), storage: MemoryLibraryStorage = MemoryLibraryStorage()) {
        library = FilterLibrary(storage: storage)
        registry = SessionRegistry(
            discoveries: [discovery], transports: [transport], budget: MemoryBudget(),
            drainInterval: .milliseconds(5))
        workspace = FilterWorkspace(library: library, persistence: MemoryDeviceFilters())
        connect(registry: registry, workspace: workspace)
        exportDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("BCMCPTests-\(UUID().uuidString)/MCP Exports")
        let registry = self.registry
        runTask = Task { await registry.run() }
        tools = MCPTools(
            registry: registry, library: library, workspace: workspace,
            exportDirectory: exportDirectory,
            fileName: { name, _ in "\(name) export.log" },
            onDeviceSelected: { [unowned self] in self.selected.append($0) },
            filterWaitTimeout: filterWaitTimeout)
    }

    isolated deinit { runTask.cancel() }

    /// Pushes `devices` and waits until every one of them is a row.
    func push(_ devices: [LogDevice]) async {
        discovery.push(devices)
        let ids = Set(devices.map(\.id))
        #expect(await eventually { ids.isSubset(of: Set(self.registry.rows.filter(\.isAvailable).map(\.id))) })
    }

    /// Streams `entries` into `device` and waits until they are stored.
    func stream(_ entries: [LogEntry], into device: String) async -> StreamSession {
        let s = registry.session(for: device)!
        s.start()
        transport.yield(entries)
        let expected = s.store.count + entries.count
        #expect(await eventually(timeout: .seconds(10)) { s.store.count == expected })
        return s
    }

    func call(_ name: String, _ args: [String: JSONValue] = [:]) async -> MCPToolResult {
        guard let tool = tools.all.first(where: { $0.name == name }) else {
            Issue.record("no tool \(name)")
            return .error("no tool")
        }
        return await tool.handler(args)
    }

    /// The result's JSON, recording an issue if it is an error.
    func json(_ name: String, _ args: [String: JSONValue] = [:]) async -> JSONValue? {
        let r = await call(name, args)
        #expect(!r.isError, "\(name) failed: \(r.text)")
        return try? JSONDecoder().decode(JSONValue.self, from: Data(r.text.utf8))
    }
}

func entry(_ i: Int, process: String = "p") -> LogEntry {
    makeEntry(UInt64(i), message: "message \(i)", process: process)
}

extension JSONValue {
    subscript(key: String) -> JSONValue? {
        if case .object(let o) = self { return o[key] }
        return nil
    }
    var array: [JSONValue] {
        if case .array(let a) = self { return a }
        return []
    }
}

@MainActor @Suite(.serialized) struct DeviceToolsTests {
    @Test func listDevicesReportsStateAndFilter() async {
        let rig = ToolRig()
        await rig.push([mac, phoneA])
        let f = rig.library.add(name: "Mine", expression: .condition(FilterCondition(field: .process, match: .is, value: "x")))
        rig.workspace.select(f.id, for: "local")
        _ = await rig.stream([entry(1), entry(2, process: "x")], into: "local")

        let devices = await rig.json("list_devices")?["devices"]?.array ?? []
        let local = devices.first { $0["id"] == .string("local") }
        #expect(local?["name"] == .string("This Mac"))
        #expect(local?["kind"] == .string("mac"))
        #expect(local?["available"] == .bool(true))
        #expect(local?["state"] == .string("streaming"))
        #expect(local?["storedEntries"] == .number(2))
        #expect(await eventually { rig.registry.session(for: "local")?.rows.count == 1 })
        let again = await rig.json("list_devices")?["devices"]?.array.first { $0["id"] == .string("local") }
        #expect(again?["visibleRows"] == .number(1))
        #expect(local?["filter"]?["name"] == .string("Mine"))
        #expect(local?["filter"]?["edited"] == .bool(false))
        #expect(local?["filter"]?["predicate"] == .string(#"process ==[c] "x""#))
        let phone = devices.first { $0["id"] == .string("phone-a") }
        #expect(phone?["kind"] == .string("physical"))
        #expect(phone?["state"] == .string("idle"))
        #expect(phone?["filter"]?["name"] == .string("Untitled"))
    }

    @Test func startStopStreamChangesStateAndSelectsDevice() async {
        let rig = ToolRig()
        await rig.push([mac])
        #expect(await rig.json("start_stream", ["device": "local"])?["state"] == .string("streaming"))
        #expect(rig.registry.session(for: "local")?.state == .streaming)
        #expect(rig.selected == ["local"])
        #expect(await rig.json("stop_stream", ["device": "local"])?["state"] == .string("paused"))
        #expect(rig.registry.session(for: "local")?.state == .paused)
        #expect(rig.selected == ["local"])
    }

    @Test func startStreamOnDisconnectedDeviceIsError() async {
        let rig = ToolRig()
        await rig.push([mac, phoneA])
        let s = await rig.stream([entry(1)], into: "phone-a")
        s.pause()
        rig.discovery.push([mac])
        #expect(await eventually { rig.registry.rows.first { $0.id == "phone-a" }?.isAvailable == false })
        let r = await rig.call("start_stream", ["device": "phone-a"])
        #expect(r.isError)
        #expect(r.text.contains("not connected"))
    }

    @Test func unknownDeviceIsError() async {
        let rig = ToolRig()
        await rig.push([mac])
        let r = await rig.call("start_stream", ["device": "nope"])
        #expect(r.isError)
        #expect(r.text.contains("list_devices"))
        #expect(await rig.call("stop_stream", [:]).isError)
    }

    @Test func fileDeviceIDIsError() async {
        let rig = ToolRig()
        await rig.push([mac])
        #expect(await rig.call("clear_logs", ["device": "file:/tmp/a.log"]).isError)
    }

    @Test func clearLogsEmptiesStore() async {
        let rig = ToolRig()
        await rig.push([mac])
        let s = await rig.stream([entry(1), entry(2)], into: "local")
        _ = await rig.json("clear_logs", ["device": "local"])
        #expect(s.store.count == 0)
    }

    @Test func countMatchesUsesGivenPredicateOrDeviceFilter() async {
        let rig = ToolRig()
        await rig.push([mac])
        let entries = (1...10).map { entry($0, process: $0 <= 3 ? "x" : "p") }
        _ = await rig.stream(entries, into: "local")
        let given = await rig.json("count_matches", ["device": "local", "predicate": #"process == "x""#])
        #expect(given?["matched"] == .number(3))
        #expect(given?["total"] == .number(10))
        let unfiltered = await rig.json("count_matches", ["device": "local"])
        #expect(unfiltered?["matched"] == .number(10))
        rig.workspace.setExpression(.condition(FilterCondition(field: .process, match: .is, value: "p")), for: "local")
        #expect(await rig.json("count_matches", ["device": "local"])?["matched"] == .number(7))
    }

    /// Review finding 2: links in a counted predicate are resolved.
    @Test func countMatchesResolvesLinks() async {
        let rig = ToolRig()
        await rig.push([mac])
        _ = rig.library.add(name: "X", expression: .condition(FilterCondition(field: .process, match: .is, value: "x")))
        _ = await rig.stream((1...10).map { entry($0, process: $0 <= 3 ? "x" : "p") }, into: "local")
        let counted = await rig.json("count_matches", ["device": "local", "predicate": #"filter == "X""#])
        #expect(counted?["matched"] == .number(3))
    }

    /// Review finding 4: a cancelled call (server turned off) writes nothing.
    @Test func cancelledSaveWritesNothing() async {
        let rig = ToolRig()
        await rig.push([mac])
        let s = await rig.stream((1...2_000).map { entry($0) }, into: "local")
        s.pause()
        rig.workspace.setExpression(.condition(FilterCondition(field: .process, match: .is, value: "p")), for: "local")
        let call = Task { await rig.call("save_logs", ["device": "local"]) }
        call.cancel()
        #expect(await call.value.isError)
        #expect(!FileManager.default.fileExists(atPath: rig.exportDirectory.path))
    }

    @Test func badPredicateReportsPosition() async {
        let rig = ToolRig()
        await rig.push([mac])
        let r = await rig.call("count_matches", ["device": "local", "predicate": #"process == "#])
        #expect(r.isError)
        #expect(r.text.hasPrefix("Predicate error at character"))
    }

    /// Review Focus 1: a save right after a filter change waits for the rescan.
    @Test func saveLogsRightAfterFilterChangeSavesOnlyMatches() async throws {
        let rig = ToolRig()
        await rig.push([mac])
        let entries = (1...5_000).map { entry($0, process: $0 % 10 == 0 ? "x" : "p") }
        let s = await rig.stream(entries, into: "local")
        s.pause()
        rig.workspace.setExpression(.condition(FilterCondition(field: .process, match: .is, value: "x")), for: "local")
        #expect(s.isFiltering)

        let result = await rig.json("save_logs", ["device": "local"])
        #expect(result?["rows"] == .number(500))
        guard case .string(let path)? = result?["path"] else { Issue.record("no path"); return }
        #expect(path == rig.exportDirectory.appendingPathComponent("This Mac export.log").path)
        let text = try String(contentsOfFile: path, encoding: .utf8)
        #expect(text.hasPrefix(BetterConsoleLogFormat.header + "\n"))
        let lines = text.split(separator: "\n").dropFirst(2)
        #expect(lines.count == 500)
    }

    @Test func saveLogsTimesOutWhileFiltering() async {
        let rig = ToolRig(filterWaitTimeout: .zero)
        await rig.push([mac])
        let s = await rig.stream((1...2_000).map { entry($0) }, into: "local")
        s.pause()
        rig.workspace.setExpression(.condition(FilterCondition(field: .process, match: .is, value: "p")), for: "local")
        let r = await rig.call("save_logs", ["device": "local"])
        #expect(r == .error("Still filtering, try again."))
    }

    @Test func saveLogsCustomPathAndErrors() async throws {
        let rig = ToolRig()
        await rig.push([mac])
        let s = await rig.stream([entry(1), entry(2)], into: "local")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("BCMCP-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let target = dir.appendingPathComponent("mine.log").path

        let saved = await rig.json("save_logs", ["device": "local", "path": .string(target)])
        #expect(saved?["path"] == .string(target))
        #expect(saved?["rows"] == .number(2))
        #expect(FileManager.default.fileExists(atPath: target))

        #expect(await rig.call("save_logs", ["device": "local", "path": "relative.log"]).isError)
        #expect(await rig.call("save_logs", ["device": "local", "path": .string(dir.path + "/missing/x.log")]).isError)
        s.clear()
        #expect(await rig.call("save_logs", ["device": "local"]) == .error("Nothing to save: the device shows no log rows."))
    }

    /// Two saves with the same default name keep both files.
    @Test func saveLogsDefaultNameDoesNotOverwrite() async {
        let rig = ToolRig()
        await rig.push([mac])
        _ = await rig.stream([entry(1)], into: "local")
        let first = await rig.json("save_logs", ["device": "local"])?["path"]
        let second = await rig.json("save_logs", ["device": "local"])?["path"]
        #expect(first == .string(rig.exportDirectory.appendingPathComponent("This Mac export.log").path))
        #expect(second == .string(rig.exportDirectory.appendingPathComponent("This Mac export 2.log").path))
    }
}
