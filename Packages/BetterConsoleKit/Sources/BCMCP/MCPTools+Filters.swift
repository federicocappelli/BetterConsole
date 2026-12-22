import Foundation
import BCFilter
import BCModel

extension MCPTools {
    var filterTools: [MCPTool] {
        let filter = Self.stringProperty("A saved filter's id, or its exact name (any case).")
        let device = Self.stringProperty("A device id from list_devices, e.g. \"local\" for this Mac.")
        let predicate = Self.stringProperty("Predicate text; empty matches everything.\n\n" + Self.predicateHelp)
        return [
            tool("list_filters", "Lists the saved filters in BetterConsole's library, with their predicates.") { [self] _ in
                .object(["filters": .array(library.filters.map(filterJSON))])
            },
            tool("get_filter", "Shows one saved filter.", properties: ["filter": filter], required: ["filter"]) { [self] args in
                filterJSON(try savedFilter(args.string("filter")))
            },
            tool(
                "create_filter",
                "Saves a new filter in the library. If the name is taken, a number is added; the result has the name used.",
                properties: ["name": Self.stringProperty("The filter's name."), "predicate": predicate],
                required: ["name", "predicate"]
            ) { [self] args in
                let name = try args.string("name")
                let expression = try parse(args.string("predicate"))
                guard FilterWorkspace.fitsDepthCap(expression) else { throw Self.tooDeep }
                return filterJSON(library.add(name: name, expression: expression))
            },
            tool(
                "update_filter",
                "Replaces a saved filter's predicate. Devices using that filter without their own edits follow.",
                properties: ["filter": filter, "predicate": predicate], required: ["filter", "predicate"]
            ) { [self] args in
                let f = try savedFilter(args.string("filter"))
                let expression = try parse(args.string("predicate"), owner: f.id)
                switch workspace.update(filterID: f.id, expression: expression) {
                case .saved: break
                case .noBaseFilter: throw ToolError(message: "The filter no longer exists.")
                case .refusedLoop: throw ToolError(message: "The predicate links a filter that links back to \"\(f.name)\".")
                case .tooDeep: throw Self.tooDeep
                }
                return filterJSON(try savedFilter(f.id.uuidString))
            },
            tool(
                "rename_filter", "Renames a saved filter. Links to it keep working.",
                properties: ["filter": filter, "name": Self.stringProperty("The new name.")],
                required: ["filter", "name"]
            ) { [self] args in
                let f = try savedFilter(args.string("filter"))
                let name = try args.string("name")
                guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw ToolError(message: "The name can't be empty.")
                }
                workspace.rename(f.id, to: name)
                return filterJSON(try savedFilter(f.id.uuidString))
            },
            tool(
                "delete_filter",
                "Deletes a saved filter from the library. Devices using it keep its predicate as an unsaved (Untitled) filter.",
                properties: ["filter": filter], required: ["filter"]
            ) { [self] args in
                let f = try savedFilter(args.string("filter"))
                workspace.delete(f.id)
                return .object(["deleted": .string(f.name)])
            },
            tool(
                "apply_filter",
                "Applies a saved filter to a device, so BetterConsole shows only matching logs, and shows that device in the app's sidebar. Pass filter null to show everything.",
                properties: [
                    "device": device,
                    "filter": .object([
                        "type": .array(["string", "null"]),
                        "description": "A saved filter's id or exact name, or null for no filter.",
                    ]),
                ],
                required: ["device"]
            ) { [self] args in
                let id = try args.string("device")
                _ = try session(id)
                let filterID = args.isNull("filter") ? nil : try savedFilter(args.string("filter")).id
                workspace.select(filterID, for: id)
                onDeviceSelected(id)
                return deviceJSON(id)
            },
            tool(
                "set_device_predicate",
                "Filters a device with a predicate without saving it in the library (the app shows the filter as edited), and shows that device in the app's sidebar. An empty predicate shows everything.",
                properties: ["device": device, "predicate": predicate], required: ["device", "predicate"]
            ) { [self] args in
                let id = try args.string("device")
                _ = try session(id)
                // Linking the filter the device is based on would loop.
                let expression = try parse(args.string("predicate"), owner: workspace.state(for: id).basedOn)
                guard workspace.setExpression(expression, for: id) else { throw Self.tooDeep }
                onDeviceSelected(id)
                return deviceJSON(id)
            },
            tool(
                "import_filters",
                "Imports filter files (.json or .bcfilter, as BetterConsole exports them) into the library.",
                properties: [
                    "paths": .object([
                        "type": "array", "items": .object(["type": "string"]),
                        "description": "Absolute paths of the files.",
                    ])
                ],
                required: ["paths"]
            ) { [self] args in
                let urls = try args.strings("paths").map { path -> URL in
                    guard path.hasPrefix("/") else { throw ToolError(message: "The path must be absolute: \(path)") }
                    return URL(fileURLWithPath: path)
                }
                let report = library.importFiles(urls)
                return .object([
                    "imported": .array(report.imported.map { .string($0.name) }),
                    "rejected": .array(report.rejected.map { .object(["file": .string($0.fileName), "reason": .string($0.reason)]) }),
                    "missingLinks": .array(report.missingLinks.map { .object(["filter": .string($0.filter), "link": .string($0.link)]) }),
                ])
            },
            tool(
                "export_filter",
                "Writes a saved filter (with the filters it links) to a file BetterConsole can import.",
                properties: [
                    "filter": filter,
                    "path": Self.stringProperty("Absolute path of the file to write."),
                    "format": .object([
                        "type": "string", "enum": .array(["json", "predicate"]),
                        "description": "json (default) or predicate (.bcfilter text).",
                    ]),
                ],
                required: ["filter", "path"]
            ) { [self] args in
                let f = try savedFilter(args.string("filter"))
                let url = try Self.checkedPath(args.string("path"))
                let format: FilterFileFormat
                switch args.optionalString("format") ?? "json" {
                case "json": format = .json
                case "predicate": format = .predicate
                case let other: throw ToolError(message: "Unknown format \"\(other)\": use json or predicate.")
                }
                try library.export(id: f.id, to: url, format: format)
                return .object(["path": .string(url.path)])
            },
        ]
    }

    static var tooDeep: ToolError { ToolError(message: "The predicate is nested too deeply.") }

    func filterJSON(_ f: SavedFilter) -> JSONValue {
        .object(["id": .string(f.id.uuidString), "name": .string(f.name), "predicate": .string(predicateText(f.expression))])
    }

    /// By id, else by exact name ignoring case.
    func savedFilter(_ reference: String) throws -> SavedFilter {
        if let id = UUID(uuidString: reference), let f = library.filter(id: id) { return f }
        let matches = library.filters.filter { $0.name.lowercased() == reference.lowercased() }
        switch matches.count {
        case 1: return matches[0]
        case 0: throw ToolError(message: "No saved filter \"\(reference)\". Call list_filters for the names.")
        default:
            throw ToolError(message: "Several filters are named \"\(reference)\"; use an id: "
                + matches.map(\.id.uuidString).joined(separator: ", "))
        }
    }
}
