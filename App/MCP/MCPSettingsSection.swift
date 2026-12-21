import AppKit
import SwiftUI
import BCMCP

/// Settings ▸ AI Integration (MCP): the opt-in toggle, port, token and the command that
/// connects Claude Code.
struct MCPSettingsSection: View {
    let environment: AppEnvironment
    @AppStorage(MCPSettings.enabledKey) private var isEnabled = false
    @AppStorage(MCPSettings.portKey) private var port = MCPSettings.defaultPort
    @State private var copied: String?

    var body: some View {
        Section("AI Integration (MCP)") {
            Toggle("Allow AI clients to control BetterConsole", isOn: $isEnabled)
            Text("AI clients such as Claude Code can manage filters, start and stop streams, clear logs and save the visible logs to a file. The server listens on this Mac only (127.0.0.1) and needs the token below.")
                .font(.callout)
                .foregroundStyle(.secondary)
            if isEnabled {
                LabeledContent("Port") {
                    TextField("Port", value: $port, format: .number.grouping(.never))
                        .labelsHidden()
                        .frame(width: 80)
                        .multilineTextAlignment(.trailing)
                }
                LabeledContent("Status") { statusText }
                HStack {
                    Button("Copy Connect Command") {
                        copy(MCPSettings.claudeCommand(port: MCPSettings().port, token: MCPSettings().token), as: "command")
                    }
                    .help("A `claude mcp add` command for Claude Code, with the token.")
                    Button("Copy Token") { copy(MCPSettings().token, as: "token") }
                    Spacer()
                    Button("Regenerate Token") {
                        var settings = MCPSettings()
                        settings.regenerateToken()
                        environment.applyMCPSettings()
                    }
                    .help("Clients using the old token are refused until they are given the new one.")
                }
                if let copied {
                    Text("Copied the \(copied) to the clipboard.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .onChange(of: isEnabled) { environment.applyMCPSettings() }
        .onChange(of: port) { environment.applyMCPSettings() }
    }

    @ViewBuilder private var statusText: some View {
        switch environment.mcp.status {
        case .off: Text("Off").foregroundStyle(.secondary)
        case .listening(let port): Text(verbatim: "Listening on 127.0.0.1:\(port)")
        case .failed(let message): Text(message).foregroundStyle(.orange)
        }
    }

    private func copy(_ text: String, as what: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copied = what
    }
}
