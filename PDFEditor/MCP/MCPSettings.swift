import SwiftUI

struct MCPSettings: View {
    @ObservedObject private var server = MCPServer.shared
    @AppStorage(MCPServer.enabledKey) private var enabled = false
    @AppStorage(MCPServer.portKey) private var port = MCPServer.defaultPort

    var body: some View {
        Section {
            Toggle("MCP Server", isOn: $enabled)
            NumberField("Port", value: $port, in: 1024 ... 65535, grouping: false)
                .disabled(enabled)
            LabeledContent("Status") {
                Text(_status)
                    .textSelection(.enabled)
            }
            if let url = server.url {
                Button("Copy URL") { Clipboard.general.write(url) }
            }
        } footer: {
            Text("Agents connected over the Model Context Protocol (MCP) can read and edit documents open in \(PDFEditorApp.name).")
        }
        .onChange(of: enabled) { $0 ? server.start(port: port) : server.stop() }
    }

    private var _status: String {
        switch server.status {
        case .stopped: String(localized: "Off")
        case .starting: String(localized: "Starting")
        case .running: server.url ?? ""
        case let .failed(reason): reason
        }
    }
}
