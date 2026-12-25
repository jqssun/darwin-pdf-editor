import Foundation
import Network

@MainActor
final class MCPServer: ObservableObject {
    static let shared = MCPServer()
    static let enabledKey = "PDFEditor.mcp.enabled"
    static let portKey = "PDFEditor.mcp.port"
    static let defaultPort = 7337
    nonisolated static let path = "/mcp"
    nonisolated static let versions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]

    enum Status: Equatable {
        case stopped
        case starting
        case running(Int)
        case failed(String)
    }

    @Published private(set) var status = Status.stopped
    private var http: HTTPServer?

    var url: String? {
        if case let .running(port) = status { "http://127.0.0.1:\(port)\(Self.path)" } else { nil }
    }

    func restore() {
        let defaults = UserDefaults.standard
        let port = defaults.integer(forKey: Self.portKey)
        if defaults.bool(forKey: Self.enabledKey) { start(port: port == 0 ? Self.defaultPort : port) }
    }

    func start(port: Int) {
        stop()
        status = .starting
        do {
            let server = try HTTPServer(port: UInt16(clamping: port)) { request in await MCPServer._respond(request) }
            server.start { [weak self] state in
                Task { @MainActor in self?._update(state, port: port) }
            }
            http = server
        } catch {
            status = .failed(error.localizedDescription)
        }
    }

    func stop() {
        http?.stop()
        http = nil
        status = .stopped
    }

    private func _update(_ state: NWListener.State, port: Int) {
        guard http != nil else { return }
        switch state {
        case .ready: status = .running(port)
        case let .failed(error), let .waiting(error): status = .failed(error.localizedDescription)
        case .cancelled: status = .stopped
        default: break
        }
    }

    private nonisolated static func _respond(_ request: HTTPRequest) async -> HTTPResponse {
        guard request.path == path else { return HTTPResponse(status: 404) }
        if let origin = request.header("Origin"), !["127.0.0.1", "localhost", "::1"].contains(URL(string: origin)?.host ?? "") {
            return HTTPResponse(status: 403)
        }
        switch request.method {
        case "POST":
            guard request.header("Content-Type")?.lowercased().hasPrefix("application/json") == true else { return HTTPResponse(status: 415) }
        case "DELETE": return HTTPResponse(status: 200)
        default: return HTTPResponse(status: 405, headers: ["Allow": "POST, DELETE"])
        }
        guard let message = try? JSON(data: request.body) else {
            return .json(_error(nil, code: -32700, message: "Parse error"))
        }
        guard let method = message["method"]?.string, let id = message["id"] else {
            return HTTPResponse(status: 202)
        }
        let params = message["params"] ?? [:]
        switch method {
        case "initialize":
            let asked = params["protocolVersion"]?.string ?? ""
            let result: JSON = [
                "protocolVersion": .string(versions.contains(asked) ? asked : versions[0]),
                "capabilities": ["tools": ["listChanged": false]],
                "serverInfo": ["name": "quartzsmith", "title": .string(PDFEditorApp.name), "version": .string(_version)],
                "instructions": .string(MCPTool.instructions)
            ]
            return .json(_result(id, result), headers: ["Mcp-Session-Id": UUID().uuidString])
        case "ping":
            return .json(_result(id, [:]))
        case "tools/list":
            return .json(_result(id, ["tools": .array(MCPTool.all.map(\.listing))]))
        case "tools/call":
            guard let name = params["name"]?.string, let tool = MCPTool.named(name) else {
                return .json(_error(id, code: -32602, message: "Unknown tool: \(params["name"]?.string ?? "")"))
            }
            return await .json(_result(id, tool.call(params["arguments"]?.object ?? [:])))
        default:
            return .json(_error(id, code: -32601, message: "Method not found: \(method)"))
        }
    }

    private nonisolated static var _version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    private nonisolated static func _result(_ id: JSON, _ result: JSON) -> JSON {
        ["jsonrpc": "2.0", "id": id, "result": result]
    }

    private nonisolated static func _error(_ id: JSON?, code: Int, message: String) -> JSON {
        ["jsonrpc": "2.0", "id": id ?? .null, "error": ["code": .integer(code), "message": .string(message)]]
    }
}
