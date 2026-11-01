import AppKit
import PDFKit

@MainActor
protocol AnnotatingTool: PageTool {
    var button: AnnotateTool { get }
    var params: ToolKind? { get }
}

extension AnnotatingTool {
    func key(_ event: NSEvent, editor: DocumentEditor) -> Bool {
        leave(event, editor: editor)
    }

    func leave(_ event: NSEvent, editor: DocumentEditor) -> Bool {
        guard event.keyCode == 53 else { return false }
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
        guard let tool = make(button, settings: settings) else { return }
        if editor.mode != .annotate {
            editor.choose(.annotate)
        }
        if let kind = tool.params, kind.markup != nil, let selection = editor.selectTool.selection {
            Markup.apply(kind, color: settings[kind].color, to: selection, editor: editor, author: settings.author)
        }
        editor.use(tool)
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

    static func make(_ button: AnnotateTool, settings: AnnotateSettings) -> AnnotatingTool? {
        switch button {
        case .highlight: MarkupTool(.highlight, settings: settings)
        case .underline: MarkupTool(settings.underline == .straight ? .underline : .squiggly, settings: settings)
        case .strikeout: MarkupTool(.strikeout, settings: settings)
        case .pen: PenTool(settings: settings)
        case .eraser: EraserTool(settings: settings)
        case .text: TextBoxTool(settings: settings)
        case .shapes where settings.shape.params.isVertex: PolygonTool(settings.shape, settings: settings)
        case .shapes: ShapeTool(settings.shape, settings: settings)
        case .note: NoteTool(settings: settings)
        case .stamp: StampTool(settings.stamp, settings: settings)
        case .signature: nil
        }
    }

    static func add(_ annotations: [PDFAnnotation], to page: PDFPage, index: Int, name: String, editor: DocumentEditor) {
        editor.perform(
            name,
            on: index,
            change: { _ in annotations.forEach(page.addAnnotation) },
            revert: { _ in annotations.reversed().forEach(page.removeAnnotation) }
        )
    }
}

extension ToolKind {
    var markup: PDFAnnotationSubtype? {
        switch self {
        case .highlight: .highlight
        case .underline: .underline
        case .squiggly: .squiggly
        case .strikeout: .strikeOut
        default: nil
        }
    }

    var name: String {
        switch self {
        case .highlight: String(localized: "Highlight")
        case .underline: String(localized: "Underline")
        case .squiggly: String(localized: "Squiggly")
        case .strikeout: String(localized: "Strikeout")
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
