import Foundation

@MainActor
protocol AnnotatingTool: PageTool {
    var button: AnnotationsTool { get }
    var params: ToolKind? { get }
}

extension AnnotatingTool {
    func command(_ key: KeyCommand, editor: DocumentEditor) -> Bool {
        leave(key, editor: editor)
    }
}

@MainActor
protocol PressTool: AnnotatingTool {
    static var hints: [String] { get }
}

extension PressTool {
    var button: AnnotationsTool {
        .stamp
    }

    var params: ToolKind? {
        nil
    }

    var cursor: Cursor {
        .crosshair
    }

    func drag(_ hit: PageHit, editor: DocumentEditor) {}

    func end(_ hit: PageHit, editor: DocumentEditor) {}

    static var fields: String {
        let fill = "\(EditorMode.forms.title) > \(FormsTool.fill.title)"
        return String(localized: "Marks and signatures are annotations and don't fill form fields. Use \(fill) for that.")
    }
}

@MainActor
enum Annotations {
    static func active(in editor: DocumentEditor) -> AnnotatingTool? {
        editor.tool as? AnnotatingTool
    }

    static func select(_ button: AnnotationsTool, editor: DocumentEditor, settings: AnnotationsSettings = .shared) {
        let tool = make(button, settings: settings)
        let selection = editor.selectTool.selection
        editor.use(tool, in: .annotations)
        if let kind = tool.params, kind.markup != nil, let selection {
            Markup.apply(kind, params: settings[kind], to: selection, editor: editor, author: settings.author)
        }
    }

    static func toggle(_ button: AnnotationsTool, editor: DocumentEditor, settings: AnnotationsSettings = .shared) {
        if active(in: editor)?.button == button {
            editor.use(editor.pointer)
        } else {
            select(button, editor: editor, settings: settings)
        }
    }

    static func select(_ shape: ShapeKind, editor: DocumentEditor, settings: AnnotationsSettings = .shared) {
        guard !shape.isAK else { return AKShapes.insert(shape, editor: editor, settings: settings) }
        settings.shape = shape
        select(.shapes, editor: editor, settings: settings)
    }

    static func select(_ pick: StampPick, editor: DocumentEditor, settings: AnnotationsSettings = .shared) {
        settings.stamp = pick
        select(.stamp, editor: editor, settings: settings)
    }

    static func make(_ button: AnnotationsTool, settings: AnnotationsSettings) -> AnnotatingTool {
        switch button {
        case .highlight: MarkupTool(.highlight, settings: settings)
        case .underline: MarkupTool(settings.squiggly ? .squiggly : .underline, settings: settings)
        case .strikethrough: MarkupTool(.strikethrough, settings: settings)
        case .pen: PenTool(settings: settings)
        case .eraser: EraserTool(settings: settings)
        case .text: TextBoxTool(settings.typewriter ? .typewriter : .text, settings: settings)
        case .shapes where settings.shape.params.isVertex: PolygonTool(settings.shape, settings: settings)
        case .shapes: ShapeTool(settings.shape, settings: settings)
        case .note: NoteTool(settings: settings)
        case .stamp: settings.stamp.tool(settings) ?? StampTool(.initial, settings: settings)
        case .link: LinkTool()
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
        case .typewriter: String(localized: "Typewriter")
        }
    }
}
