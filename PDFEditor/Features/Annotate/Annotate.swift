import AppKit

@MainActor
protocol AnnotatingTool: PageTool {
    var button: AnnotateTool { get }
    var params: ToolKind? { get }
}

extension AnnotatingTool {
    func command(_ selector: Selector, editor: DocumentEditor) -> Bool {
        leave(selector, editor: editor)
    }

    func leave(_ selector: Selector, editor: DocumentEditor) -> Bool {
        guard selector == #selector(NSResponder.cancelOperation(_:)) else { return false }
        editor.use(editor.pointer)
        return true
    }
}

@MainActor
enum Annotate {
    static func active(in editor: DocumentEditor) -> AnnotatingTool? {
        editor.tool as? AnnotatingTool
    }

    static func select(_ button: AnnotateTool, editor: DocumentEditor, settings: AnnotateSettings = .shared) {
        let tool = make(button, settings: settings)
        let selection = editor.selectTool.selection
        editor.use(tool, in: .annotate)
        if let kind = tool.params, kind.markup != nil, let selection {
            Markup.apply(kind, params: settings[kind], to: selection, editor: editor, author: settings.author)
        }
    }

    static func toggle(_ button: AnnotateTool, editor: DocumentEditor, settings: AnnotateSettings = .shared) {
        if active(in: editor)?.button == button {
            editor.use(editor.pointer)
        } else {
            select(button, editor: editor, settings: settings)
        }
    }

    static func select(_ shape: ShapeKind, editor: DocumentEditor, settings: AnnotateSettings = .shared) {
        guard !shape.isAK else { return AKShapes.insert(shape, editor: editor, settings: settings) }
        settings.shape = shape
        select(.shapes, editor: editor, settings: settings)
    }

    static func make(_ button: AnnotateTool, settings: AnnotateSettings) -> AnnotatingTool {
        switch button {
        case .highlight: MarkupTool(.highlight, settings: settings)
        case .underline: MarkupTool(settings.squiggly ? .squiggly : .underline, settings: settings)
        case .strikethrough: MarkupTool(.strikethrough, settings: settings)
        case .pen: PenTool(settings: settings)
        case .eraser: EraserTool(settings: settings)
        case .text: TextBoxTool(settings: settings)
        case .shapes where settings.shape.params.isVertex: PolygonTool(settings.shape, settings: settings)
        case .shapes: ShapeTool(settings.shape, settings: settings)
        case .note: NoteTool(settings: settings)
        case .stamp: StampTool(settings.stamp, settings: settings)
        }
    }
}

extension ToolKind {
    var markup: String? {
        switch self {
        case .highlight: "Highlight"
        case .underline: "Underline"
        case .squiggly: "Squiggly"
        case .strikethrough: "StrikeOut"
        default: nil
        }
    }

    var name: String {
        switch self {
        case .highlight: String(localized: "Highlight")
        case .underline: String(localized: "Underline")
        case .squiggly: String(localized: "Squiggly")
        case .strikethrough: String(localized: "Strikethrough")
        case .pen: String(localized: "Pen")
        case .eraser: String(localized: "Eraser")
        case .text: String(localized: "Text")
        case .rect: String(localized: "Rectangle")
        case .ellipse: String(localized: "Oval")
        case .polygon: String(localized: "Customizable Polygon")
        case .polyline: String(localized: "Polyline")
        case .line: String(localized: "Line")
        case .arrow: String(localized: "Arrow")
        case .note: String(localized: "Note")
        case .akShape: String(localized: "Shape")
        case .formText: String(localized: "Add Text")
        case .date: String(localized: "Insert Date")
        }
    }
}
