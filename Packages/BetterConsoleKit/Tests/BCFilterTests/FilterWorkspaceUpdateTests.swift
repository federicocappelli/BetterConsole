import Foundation
import Testing
@testable import BCFilter

/// `FilterWorkspace.update(filterID:expression:)`: changing a library filter by id (the MCP
/// `update_filter` tool), with Save's propagation and checks.
@MainActor @Suite struct FilterWorkspaceUpdateTests {
    private func cond(_ v: String) -> FilterExpression {
        .condition(FilterCondition(field: .process, match: .is, value: v))
    }

    @MainActor final class Box { var calls: [(String, FilterExpression?)] = [] }

    private func rig() -> (FilterLibrary, FilterWorkspace, Box) {
        let library = FilterLibrary(storage: FakeStorage())
        let workspace = FilterWorkspace(library: library, persistence: MemoryPersistence())
        let box = Box()
        workspace.onExpressionChange = { id, e in box.calls.append((id, e)) }
        return (library, workspace, box)
    }

    @Test func updateChangesLibraryAndUneditedDevices() {
        let (library, workspace, box) = rig()
        let f = library.add(name: "F", expression: cond("A"))
        workspace.select(f.id, for: "A")
        workspace.select(f.id, for: "B")
        workspace.setExpression(cond("B edit"), for: "B")
        box.calls.removeAll()

        let result = workspace.update(filterID: f.id, expression: cond("New"))

        #expect(result == .saved)
        #expect(library.filter(id: f.id)?.expression == cond("New"))
        #expect(workspace.state(for: "A") == DeviceFilterState(basedOn: f.id, expression: cond("New"), isEdited: false))
        #expect(workspace.state(for: "B") == DeviceFilterState(basedOn: f.id, expression: cond("B edit"), isEdited: true))
        #expect(box.calls.map(\.0) == ["A"])
    }

    @Test func updateUnknownIDIsNoBaseFilter() {
        let (library, workspace, _) = rig()
        let f = library.add(name: "F", expression: cond("A"))
        #expect(workspace.update(filterID: UUID(), expression: cond("X")) == .noBaseFilter)
        #expect(library.filter(id: f.id)?.expression == cond("A"))
    }

    @Test func updateRefusesLoop() {
        let (library, workspace, _) = rig()
        let g = library.add(name: "G", expression: cond("A"))
        let f = library.add(name: "F", expression: .link(g.id))
        #expect(workspace.update(filterID: g.id, expression: .link(f.id)) == .refusedLoop)
        #expect(library.filter(id: g.id)?.expression == cond("A"))
    }

    @Test func updateRefusesTooDeep() {
        let (library, workspace, _) = rig()
        let f = library.add(name: "F", expression: cond("A"))
        var deep = cond("x")
        for _ in 0...FilterFile.maxDepth { deep = .not(deep) }
        #expect(workspace.update(filterID: f.id, expression: deep) == .tooDeep)
        #expect(library.filter(id: f.id)?.expression == cond("A"))
    }
}
