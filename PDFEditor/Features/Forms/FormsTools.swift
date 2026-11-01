import AppKit
import PDFKit
import Vision

/// date format is runtime-only, contents is plain text
enum DatePresets {
    static let key = "dateFormatString"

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

@MainActor
final class FormsTools: ObservableObject {
    let text = TextBoxTool(.formText, settings: .shared)
    let date = TextBoxTool(.date, settings: .shared)
    let checkmark = MarkTool(.checkmark)
    let cross = MarkTool(.cross)
    let image = ImageTool()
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
        (editor.formFiller as? FormFiller)?.end(editor: editor)
        let page = hit.page
        if let existing = Self.mark(at: hit.point, on: page) {
            editor.perform(
                String(localized: "Delete"),
                on: hit.index,
                change: { _ in page.removeAnnotation(existing) },
                revert: { _ in page.addAnnotation(existing) }
            )
            return
        }
        let added = Self.annotation(mark, in: Self.rect(around: hit.point, on: page))
        let name = mark == .checkmark ? String(localized: "Checkmark") : String(localized: "Cross")
        editor.perform(name, on: hit.index, change: { _ in page.addAnnotation(added) }, revert: { _ in page.removeAnnotation(added) })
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
        let annotation = ArtAnnotation(bounds: rect, forType: .stamp, withProperties: nil)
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
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )
        else { return [] }
        context.setFillColor(.white)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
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
        (editor.formFiller as? FormFiller)?.end(editor: editor)
    }

    func drag(_ hit: PageHit, editor: DocumentEditor) {}

    func end(_ hit: PageHit, editor: DocumentEditor) {
        guard let image = ImagePicker.image(message: String(localized: "Choose an image to insert in a page."))?
            .cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        Self.place(image, at: hit.point, page: hit.index, editor: editor)
    }

    static func place(_ image: CGImage, at point: CGPoint, page index: Int, editor: DocumentEditor) {
        guard let page = editor.document.page(at: index) else { return }
        let crop = page.bounds(for: .cropBox)
        let k = min(1, crop.width / 2 / CGFloat(image.width), crop.height / 2 / CGFloat(image.height))
        let size = CGSize(width: CGFloat(image.width) * k, height: CGFloat(image.height) * k)
        let annotation = ArtAnnotation(
            bounds: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height),
            forType: .stamp,
            withProperties: nil
        )
        annotation.art = ImageSignature(image: image)
        editor.perform(
            String(localized: "Insert Image"),
            on: index,
            change: { _ in page.addAnnotation(annotation) },
            revert: { _ in page.removeAnnotation(annotation) }
        )
    }
}
