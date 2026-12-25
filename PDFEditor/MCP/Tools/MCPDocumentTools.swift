import Foundation

extension MCPSchema {
    static let document = string()
    static let destination = string("file to write (default: named after the document, in the MCP folder)")
}

extension MCPTool {
    static let lifecycle = [documents, openDocument, newDocument, saveDocument, saveDocumentAs, revertDocumentToSaved, close, undo, redo]

    static let documents = MCPTool(
        name: "documents",
        description: "Lists the open documents and the path of the MCP folder. edited means it has changes that are not on disk yet.",
        input: MCPSchema.object([:]),
        readOnly: true
    ) { _ in
        .json(["documents": .array(MCPDocument.all.map(\.summary)), "folder": .string(MCPDocument.outputs.path)])
    }

    static let openDocument = MCPTool(
        name: "openDocument",
        description: "Opens a PDF in the app.",
        input: MCPSchema.object([
            "path": MCPSchema.string(),
            "password": MCPSchema.string("user or owner password")
        ], required: ["path"])
    ) { input in
        try await .json(MCPDocument.open(input.required("path", "a string", \.string), password: input.string("password") ?? "").summary)
    }

    static let saveDocument = MCPTool(
        name: "saveDocument",
        description: "Saves now, without waiting for autosave.",
        input: MCPSchema.object([:])
    ) { document, input in
        try await document.save()
        return .json(document.summary.merging(["saved": true]))
    }

    static let newDocument = MCPTool(
        name: "newDocument",
        description: "Creates a document with one blank page. Without a path it stays untitled until saveDocumentAs (Mac) or goes to the app's Documents folder (iPad).",
        input: MCPSchema.object(["path": MCPSchema.string("where to save it")])
    ) { input in
        let made = try await MCPDocument.untitled().ready()
        guard let path = try input.string("path") else { return .json(made.summary) }
        return try await .json(made.save(as: MCPDocument.prepared(path)).summary)
    }

    static let saveDocumentAs = MCPTool(
        name: "saveDocumentAs",
        description: "Saves to path and continues in that file. The old file stays as it was last saved or autosaved.",
        input: MCPSchema.object([
            "path": MCPSchema.string()
        ], required: ["path"])
    ) { document, input in
        let url = try MCPDocument.prepared(input.required("path", "a string", \.string))
        return try await .json(document.save(as: url).summary.merging(["folder": .string(MCPDocument.outputs.path)]))
    }

    static let revertDocumentToSaved = MCPTool(
        name: "revertDocumentToSaved",
        description: "Goes back to the file on disk. Autosave has usually written most changes already, use undo in that case.",
        input: MCPSchema.object([:])
    ) { document, input in
        try document.revert()
        return try await .json(document.ready().summary)
    }

    static let close = MCPTool(
        name: "close",
        description: "Closes the document. If there are unsaved changes, save or revert first.",
        input: MCPSchema.object([:])
    ) { document, input in
        guard !document.isEdited else { throw MCPError("\(document.name) has unsaved changes, save or revert first") }
        document.close()
        return .json(["documents": .array(MCPDocument.all.map(\.summary))])
    }

    static let undo = MCPTool(
        name: "undo",
        description: "Undoes the last change. undo and redo in the result name the next steps.",
        input: MCPSchema.object([:])
    ) { document, _ in
        try document._step(\.canUndo, "there is nothing to undo") { $0.undo() }
    }

    static let redo = MCPTool(
        name: "redo",
        description: "Redoes the last undone change.",
        input: MCPSchema.object([:])
    ) { document, _ in
        try document._step(\.canRedo, "there is nothing to redo") { $0.redo() }
    }
}

private extension MCPDocument {
    func _step(_ can: KeyPath<UndoManager, Bool>, _ none: String, _ change: (UndoManager) -> Void) throws -> MCPOutput {
        let undo = try editor().undoManager
        guard undo[keyPath: can] else { throw MCPError(none) }
        change(undo)
        return .json([
            "document": .string(name),
            "canUndo": .bool(undo.canUndo), "undo": .string(undo.undoActionName),
            "canRedo": .bool(undo.canRedo), "redo": .string(undo.redoActionName)
        ])
    }
}
