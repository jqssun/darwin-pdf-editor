import AppKit
import PDFKit
import SwiftUI
import Vision

/// date format is runtime only
enum DatePresets {
    static let key = "PDFEditor.forms.dateFormat"

    static var format: String {
        get { UserDefaults.standard.string(forKey: key) ?? formats()[0] }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }

    static func formats(locale: Locale = .current) -> [String] {
        [DateFormatter.Style.long, .medium, .short].map { style in
            let formatter = DateFormatter()
            formatter.locale = locale
            formatter.dateStyle = style
            formatter.timeStyle = .none
            return formatter.dateFormat
        }
    }

    static func string(_ date: Date, format: String, locale: Locale = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.dateFormat = format
        return formatter.string(from: date)
    }
}

enum FormsTool: CaseIterable, Identifiable {
    case text, signature, date, checkmark, cross, image

    var id: Self {
        self
    }

    var title: LocalizedStringKey {
        switch self {
        case .text: "Text"
        case .signature: "Signature"
        case .date: "Date"
        case .checkmark: "Checkmark"
        case .cross: "Cross"
        case .image: "Image"
        }
    }

    var symbol: String {
        switch self {
        case .text: "character.textbox"
        case .signature: "signature"
        case .date: "calendar"
        case .checkmark: "checkmark"
        case .cross: "xmark"
        case .image: "photo"
        }
    }
}

@MainActor
final class FormsSession: ObservableObject, EditorSession {
    static let mode = EditorMode.forms
    unowned let editor: DocumentEditor
    let text = TextBoxTool(.formText, settings: .shared)
    let date = TextBoxTool(.date, settings: .shared)
    let checkmark = MarkTool(.checkmark)
    let cross = MarkTool(.cross)
    let image = ImageTool()

    init(editor: DocumentEditor) {
        self.editor = editor
    }

    /// signature tool comes from picker so only active one counts
    func page(_ tool: FormsTool) -> PageTool? {
        switch tool {
        case .text: text
        case .signature: editor.tool as? SignatureTool
        case .date: date
        case .checkmark: checkmark
        case .cross: cross
        case .image: image
        }
    }

    /// signature always asks which one first
    func select(_ tool: FormsTool) {
        if tool == .signature {
            if editor.mode != Self.mode { editor.choose(Self.mode) }
            SignatureList.present(editor: editor)
        } else if let page = page(tool) {
            editor.use(page, in: Self.mode)
        }
    }
}

@MainActor
final class MarkTool: PageTool {
    static let names = Set(Mark.allCases.map { "/" + $0.rawValue })

    let mark: Mark

    init(_ mark: Mark) {
        self.mark = mark
    }

    var cursor: NSCursor {
        .crosshair
    }

    func begin(_ hit: PageHit, editor: DocumentEditor) {
        editor.formFiller.end(editor: editor)
        let page = hit.page
        if let existing = Self.mark(at: hit.point, on: page) {
            return editor.remove([existing], from: page, name: String(localized: "Delete"))
        }
        let added = Self.annotation(mark, in: Self.rect(around: hit.point, on: page))
        editor.add([added], to: page, name: mark == .checkmark ? String(localized: "Checkmark") : String(localized: "Cross"))
    }

    func drag(_ hit: PageHit, editor: DocumentEditor) {}

    func end(_ hit: PageHit, editor: DocumentEditor) {}

    static func mark(at point: CGPoint, on page: PDFPage) -> PDFAnnotation? {
        let probe = CGRect(x: point.x - 2.5, y: point.y - 2.5, width: 5, height: 5)
        return page.annotations.last { annotation in
            annotation.type == "Stamp" && names.contains(annotation.value(forAnnotationKey: .iconName) as? String ?? "") && annotation
                .bounds.intersects(probe)
        }
    }

    static func annotation(_ mark: Mark, in rect: CGRect) -> PDFAnnotation {
        let annotation = StyledAnnotation(.stamp, bounds: rect, author: AnnotateSettings.shared.author)
        annotation.art = mark
        annotation.setValue("/" + mark.rawValue, forAnnotationKey: .iconName)
        return annotation
    }

    static func rect(around point: CGPoint, on page: PDFPage) -> CGRect {
        let area = CGRect(x: point.x - 15, y: point.y - 15, width: 30, height: 30).intersection(page.bounds(for: .cropBox))
        let found = boxes(in: area, on: page).filter { $0.contains(point) }.min { $0.width * $0.height < $1.width * $1.height }
        let box = found ?? CGRect(x: point.x - 7.5, y: point.y - 7.5, width: 15, height: 15)
        return box.integral.insetBy(dx: -0.5, dy: -0.5)
    }

    static func boxes(in area: CGRect, on page: PDFPage, scale: CGFloat = 4) -> [CGRect] {
        guard !area.isEmpty, let source = page.pageRef else { return [] }
        let width = Int(area.width * scale), height = Int(area.height * scale)
        guard let context = CGContext.paper(width: width, height: height) else { return [] }
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -area.minX, y: -area.minY)
        context.drawPDFPage(source)
        guard let image = context.makeImage() else { return [] }
        let request = VNDetectRectanglesRequest()
        request.maximumObservations = 5
        request.minimumAspectRatio = 0.8
        request.maximumAspectRatio = 1.0
        try? VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).map { observation in
            let box = observation.boundingBox
            return CGRect(
                x: area.minX + box.minX * area.width,
                y: area.minY + box.minY * area.height,
                width: box.width * area.width,
                height: box.height * area.height
            )
        }
    }
}

@MainActor
final class ImageTool: PageTool {
    var cursor: NSCursor {
        .crosshair
    }

    func begin(_ hit: PageHit, editor: DocumentEditor) {
        editor.formFiller.end(editor: editor)
    }

    func drag(_ hit: PageHit, editor: DocumentEditor) {}

    func end(_ hit: PageHit, editor: DocumentEditor) {
        guard let image = ImagePicker.image(message: String(localized: "Choose an image to insert in a page."))?.cgImage else { return }
        Self.place(image, at: hit.point, page: hit.index, editor: editor)
    }

    static func place(_ image: CGImage, at point: CGPoint, page index: Int, editor: DocumentEditor) {
        guard let page = editor.document.page(at: index) else { return }
        let annotation = ImageStamp.annotation(image, author: AnnotateSettings.shared.author)
        StampTool.place(annotation, at: point, on: page, editor: editor, name: String(localized: "Insert Image"))
    }
}
