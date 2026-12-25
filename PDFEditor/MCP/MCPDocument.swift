import Foundation
import UniformTypeIdentifiers

@MainActor
struct MCPDocument {
    let file: PDFFileDocument
    let reader: ReaderController

    var model: ReaderModel {
        reader.model
    }

    var name: String {
        file.title
    }

    var url: URL? {
        let url: URL? = file.fileURL
        return url
    }

    func editor() throws -> DocumentEditor {
        guard let editor = model.editor else { throw MCPError("\(name) is locked or still opening") }
        return editor
    }

    func perform(_ name: String, _ body: (DocumentEditor) throws -> Void) throws {
        try outsideEvents { editor in try editor.perform(name) { try body(editor) } }
    }

    func outsideEvents<T>(_ body: (DocumentEditor) throws -> T) throws -> T {
        let editor = try editor()
        let undo = editor.undoManager
        undo.groupsByEvent = false
        defer { undo.groupsByEvent = true }
        return try body(editor)
    }

    var summary: JSON {
        var info: [String: JSON] = ["name": .string(name), "edited": .bool(isEdited)]
        if let url { info["path"] = .string(Self.standard(url).path) }
        if let doc = model.editor?.doc {
            info["pageCount"] = .integer(doc.pageCount)
            info["encrypted"] = .bool(doc.isEncrypted)
            info["signed"] = .bool(doc.isSigned)
        }
        return .object(info)
    }

    static func resolve(_ input: MCPInput) throws -> MCPDocument {
        let open = all
        guard let wanted = try input.string("document") else {
            if open.count == 1 { return open[0] }
            throw MCPError(open.isEmpty ? "there is no open document" : "several documents are open, pass document: \(_names(open))")
        }
        let target = standard(wanted)
        let found = open.first { $0.url.map(standard) == target }
            ?? open.first { $0.name == wanted || $0.url?.lastPathComponent == wanted }
        guard let found else { throw MCPError("\(wanted) is not open (open: \(_names(open)))") }
        return found
    }

    static func open(_ path: String, password: String) async throws -> MCPDocument {
        let url = standard(path)
        if let shown = all.first(where: { $0.url.map(standard) == url }) { return try await shown.ready() }
        guard FileManager.default.isReadableFile(atPath: url.path) else { throw _unreadable(url) }
        return try await load(url, password: password).ready()
    }

    func ready() async throws -> MCPDocument {
        for _ in 0 ..< 150 where model.editor == nil {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        guard model.editor != nil else { throw MCPError("\(name) is locked or still opening. If it has a password, close it and use openDocument with password") }
        return self
    }

    static var outputs: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("MCP", isDirectory: true)
    }

    static func source(_ path: String, password: String) throws -> Doc {
        let url = standard(path)
        if let open = all.first(where: { $0.url.map(standard) == url }), let editor = open.model.editor { return try Exporter.copy(of: editor) }
        return try Doc(data: read(path), password: password)
    }

    static func prepared(_ path: String) throws -> URL {
        let url = standard(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        return url
    }

    static func embed(_ path: String, mime: String? = nil, in doc: Doc) throws -> (spec: PDFValue, name: String) {
        let data = try read(path)
        let url = standard(path)
        let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        let type = mime ?? UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        return (doc.embed(data, named: url.lastPathComponent, mime: type, modified: modified), url.lastPathComponent)
    }

    static func read(_ path: String) throws -> Data {
        let url = standard(path)
        guard let data = FileManager.default.contents(atPath: url.path) else { throw _unreadable(url) }
        return data
    }

    static func write(_ data: Data, named name: String, extension ext: String? = "pdf", to path: String? = nil) throws -> URL {
        let named = ext.map { outputs.appendingPathComponent(name).appendingPathExtension($0) } ?? outputs.appendingPathComponent(name)
        let url = path.map(standard) ?? named
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        } catch {
            throw MCPError("\(error.localizedDescription) Only \(outputs.path) and files opened by the user are writable.")
        }
        return url
    }

    private static func _unreadable(_ url: URL) -> MCPError {
        MCPError("cannot read \(url.path). If the path is right, it is outside the sandbox and the user has to open it first or copy it to \(outputs.path)")
    }

    static func standard(_ path: String) -> URL {
        let expanded = (path as NSString).expandingTildeInPath
        return standard(expanded.hasPrefix("/") ? URL(fileURLWithPath: expanded) : outputs.appendingPathComponent(expanded))
    }

    static func standard(_ url: URL) -> URL {
        url.standardizedFileURL.resolvingSymlinksInPath()
    }

    private static func _names(_ open: [MCPDocument]) -> String {
        open.map(\.name).joined(separator: ", ")
    }
}
