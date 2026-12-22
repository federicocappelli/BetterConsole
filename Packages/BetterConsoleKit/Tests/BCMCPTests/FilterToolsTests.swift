import Foundation
import Testing
import BCFilter
import BCModel
@testable import BCMCP

@MainActor @Suite(.serialized) struct FilterToolsTests {
    private func cond(_ v: String) -> FilterExpression {
        .condition(FilterCondition(field: .process, match: .is, value: v))
    }

    private func tempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("BCMCP-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test func helpExamplesParse() throws {
        let rig = ToolRig()
        let examples = MCPTools.predicateHelp.split(separator: "\n")
            .filter { $0.hasPrefix("- `") }
            .map { $0.dropFirst(3).dropLast() }
        #expect(examples.count == 3)
        for e in examples { _ = try rig.tools.parse(String(e)) }
    }

    @Test func createListGetRoundTrip() async {
        let rig = ToolRig()
        let created = await rig.json("create_filter", ["name": "Errors", "predicate": "messageType == error"])
        #expect(created?["name"] == .string("Errors"))
        #expect(created?["predicate"] == .string("messageType == error"))
        let list = await rig.json("list_filters")?["filters"]?.array ?? []
        #expect(list.contains { $0["id"] == created?["id"] })
        #expect(await rig.json("get_filter", ["filter": "errors"])?["id"] == created?["id"])
        if case .string(let id)? = created?["id"] {
            #expect(await rig.json("get_filter", ["filter": .string(id)])?["name"] == .string("Errors"))
        }
    }

    /// Review Focus 2.
    @Test func createDuplicateNameIsUniqued() async {
        let rig = ToolRig()
        _ = await rig.json("create_filter", ["name": "Errors", "predicate": ""])
        #expect(await rig.json("create_filter", ["name": "Errors", "predicate": ""])?["name"] == .string("Errors 2"))
    }

    @Test func unknownFilterIsError() async {
        let rig = ToolRig()
        let r = await rig.call("get_filter", ["filter": "Nope"])
        #expect(r.isError)
        #expect(r.text.contains("list_filters"))
    }

    /// Two library entries with the same name (possible in a hand-edited library file).
    @Test func ambiguousNameIsError() async throws {
        let storage = MemoryLibraryStorage()
        let a = SavedFilter(name: "Dup", expression: nil), b = SavedFilter(name: "dup", expression: nil)
        let file: JSONValue = .object([
            "version": .number(1), "starterCreated": .bool(true),
            "filters": .array([a, b].map { .object(["id": .string($0.id.uuidString), "name": .string($0.name)]) }),
        ])
        try storage.save(JSONEncoder().encode(file))
        let rig = ToolRig(storage: storage)
        #expect(rig.library.filters.count == 2)
        let r = await rig.call("get_filter", ["filter": "Dup"])
        #expect(r.isError)
        #expect(r.text.contains(a.id.uuidString) && r.text.contains(b.id.uuidString))
    }

    /// Review Focus 3.
    @Test func predicateLinksByName() async {
        let rig = ToolRig()
        let base = rig.library.add(name: "Base", expression: cond("x"))
        let created = await rig.json("create_filter", ["name": "Uses", "predicate": #"filter == "base""#])
        if case .string(let id)? = created?["id"], let uuid = UUID(uuidString: id) {
            #expect(rig.library.filter(id: uuid)?.expression == .link(base.id))
        } else {
            Issue.record("no id")
        }
        #expect(created?["predicate"] == .string(#"filter == "Base""#))
    }

    @Test func updateFilterLoopIsError() async {
        let rig = ToolRig()
        let g = rig.library.add(name: "G", expression: cond("x"))
        _ = rig.library.add(name: "F", expression: .link(g.id))
        let r = await rig.call("update_filter", ["filter": "G", "predicate": #"filter == "F""#])
        #expect(r.isError)
        #expect(rig.library.filter(id: g.id)?.expression == cond("x"))
    }

    @Test func badPredicateIsError() async {
        let rig = ToolRig()
        let r = await rig.call("create_filter", ["name": "Bad", "predicate": "process =="])
        #expect(r.isError)
        #expect(r.text.hasPrefix("Predicate error at character"))
        #expect(rig.library.filters.allSatisfy { $0.name != "Bad" })
    }

    @Test func updateFilterPropagatesToUneditedDevice() async {
        let rig = ToolRig()
        await rig.push([mac])
        let f = rig.library.add(name: "F", expression: cond("x"))
        rig.workspace.select(f.id, for: "local")
        let updated = await rig.json("update_filter", ["filter": "F", "predicate": #"process == "y""#])
        #expect(updated?["predicate"] == .string(#"process ==[c] "y""#))
        #expect(rig.registry.session(for: "local")?.filter == (try? rig.tools.parse(#"process == "y""#)))
    }

    @Test func renameAndDelete() async {
        let rig = ToolRig()
        let f = rig.library.add(name: "F", expression: cond("x"))
        rig.workspace.select(f.id, for: "local")
        #expect(await rig.json("rename_filter", ["filter": "F", "name": "G"])?["name"] == .string("G"))
        #expect(rig.workspace.displayName(for: "local") == "G")
        _ = await rig.json("delete_filter", ["filter": "G"])
        #expect(rig.library.filter(id: f.id) == nil)
        #expect(rig.workspace.displayName(for: "local") == "Untitled")
        #expect(rig.workspace.state(for: "local").isEdited)
    }

    /// Review minor 8.
    @Test func renameToEmptyNameIsError() async {
        let rig = ToolRig()
        let f = rig.library.add(name: "F", expression: cond("x"))
        #expect(await rig.call("rename_filter", ["filter": "F", "name": "  "]) == .error("The name can't be empty."))
        #expect(rig.library.filter(id: f.id)?.name == "F")
    }

    @Test func applyFilterSelectsDeviceAndFilters() async {
        let rig = ToolRig()
        await rig.push([mac])
        let f = rig.library.add(name: "F", expression: cond("x"))
        let device = await rig.json("apply_filter", ["device": "local", "filter": "F"])
        #expect(device?["filter"]?["name"] == .string("F"))
        #expect(rig.workspace.state(for: "local").basedOn == f.id)
        #expect(rig.registry.session(for: "local")?.filter == cond("x"))
        #expect(rig.selected == ["local"])
    }

    @Test func applyNullClears() async {
        let rig = ToolRig()
        await rig.push([mac])
        let f = rig.library.add(name: "F", expression: cond("x"))
        rig.workspace.select(f.id, for: "local")
        _ = await rig.json("apply_filter", ["device": "local", "filter": .null])
        #expect(rig.workspace.state(for: "local") == .empty)
        #expect(rig.registry.session(for: "local")?.filter == nil)
    }

    @Test func setDevicePredicateMarksEdited() async {
        let rig = ToolRig()
        await rig.push([mac])
        let f = rig.library.add(name: "F", expression: cond("x"))
        rig.workspace.select(f.id, for: "local")
        let device = await rig.json("set_device_predicate", ["device": "local", "predicate": #"process == "z""#])
        #expect(device?["filter"]?["edited"] == .bool(true))
        #expect(device?["filter"]?["name"] == .string("F"))
        #expect(rig.library.filter(id: f.id)?.expression == cond("x"))
        #expect(rig.registry.session(for: "local")?.filter == (try? rig.tools.parse(#"process == "z""#)))
        #expect(rig.selected == ["local"])
        _ = await rig.json("set_device_predicate", ["device": "local", "predicate": ""])
        #expect(rig.registry.session(for: "local")?.filter == nil)
    }

    /// Review finding 3: a device's predicate can't link the filter it is based on.
    @Test func setDevicePredicateLinkingOwnFilterIsError() async {
        let rig = ToolRig()
        await rig.push([mac])
        let f = rig.library.add(name: "F", expression: cond("x"))
        rig.workspace.select(f.id, for: "local")
        let r = await rig.call("set_device_predicate", ["device": "local", "predicate": #"filter == "F""#])
        #expect(r.isError)
        #expect(rig.workspace.state(for: "local").isEdited == false)
    }

    @Test func exportThenImportRoundTrip() async throws {
        let rig = ToolRig()
        let dir = try tempDir()
        _ = rig.library.add(name: "F", expression: cond("x"))
        for format in ["json", "predicate"] {
            let path = dir.appendingPathComponent("F-\(format).\(format == "json" ? "json" : "bcfilter")").path
            #expect(await rig.json("export_filter", ["filter": "F", "path": .string(path), "format": .string(format)])?["path"] == .string(path))
            let report = await rig.json("import_filters", ["paths": .array([.string(path)])])
            #expect(report?["imported"]?.array.count == 1)
        }
        #expect(rig.library.filters.filter { $0.expression == cond("x") }.count == 3)
        #expect(await rig.call("export_filter", ["filter": "F", "path": "rel.json"]).isError)
        #expect(await rig.call("export_filter", ["filter": "F", "path": .string(dir.path + "/x.json"), "format": "xml"]).isError)
    }

    @Test func importReportsRejectedFile() async throws {
        let rig = ToolRig()
        let bad = try tempDir().appendingPathComponent("bad.json")
        try Data("not a filter".utf8).write(to: bad)
        let report = await rig.json("import_filters", ["paths": .array([.string(bad.path)])])
        #expect(report?["imported"]?.array.isEmpty == true)
        #expect(report?["rejected"]?.array.first?["file"] == .string("bad.json"))
    }
}
