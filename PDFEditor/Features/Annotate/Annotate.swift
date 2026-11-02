import AppKit
import PDFKit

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
            Markup.apply(kind, color: settings[kind].color, to: selection, editor: editor, author: settings.author)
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
        settings.shape = shape
        select(.shapes, editor: editor, settings: settings)
    }

    static func select(_ style: UnderlineStyle, editor: DocumentEditor, settings: AnnotateSettings = .shared) {
        settings.underline = style
        select(.underline, editor: editor, settings: settings)
    }

    static func color(_ slot: Int?, editor: DocumentEditor, settings: AnnotateSettings = .shared) {
        guard let kind = active(in: editor)?.params, let palette = kind.palette else { return }
        if let slot, palette.colors.indices.contains(slot) {
            settings[kind].color = palette.colors[slot]
        } else if slot == nil, palette.custom != nil {
            settings[kind].color = settings[kind].custom
        }
    }

    static func make(_ button: AnnotateTool, settings: AnnotateSettings) -> AnnotatingTool {
        switch button {
        case .highlight: MarkupTool(.highlight, settings: settings)
        case .underline: MarkupTool(settings.underline == .straight ? .underline : .squiggly, settings: settings)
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
    var markup: PDFAnnotationSubtype? {
        switch self {
        case .highlight: .highlight
        case .underline: .underline
        case .squiggly: .squiggly
        case .strikethrough: .strikeOut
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
        case .polygon: String(localized: "Polygon")
        case .polyline: String(localized: "Polyline")
        case .line: String(localized: "Line")
        case .arrow: String(localized: "Arrow")
        case .note: String(localized: "Note")
        case .formText: String(localized: "Add Text")
        case .date: String(localized: "Insert Date")
        }
    }
}
