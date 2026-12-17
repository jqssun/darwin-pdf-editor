import Vision
#if os(macOS)
import AppKit
#else
import UIKit
#endif

enum Mark: String, Art, CaseIterable, Codable {
    case checkmark = "Checkmark"
    case cross = "Cross"

    var title: String {
        switch self {
        case .checkmark: String(localized: "Checkmark")
        case .cross: String(localized: "Cross")
        }
    }

    func draw(in rect: CGRect, context: CGContext) {
        let side = min(rect.width, rect.height)
        let box = CGRect(x: rect.midX - side / 2, y: rect.midY - side / 2, width: side, height: side).insetBy(
            dx: side * 0.15,
            dy: side * 0.15
        )
        context.saveGState()
        context.setStrokeColor(PlatformColor.black.cgColor)
        context.setLineWidth(max(1, side * 0.12))
        context.setLineCap(.round)
        context.setLineJoin(.round)
        switch self {
        case .checkmark:
            context.move(to: CGPoint(x: box.minX, y: box.minY + box.height * 0.5))
            context.addLine(to: CGPoint(x: box.minX + box.width * 0.38, y: box.minY + box.height * 0.1))
            context.addLine(to: CGPoint(x: box.maxX, y: box.maxY))
        case .cross:
            context.move(to: CGPoint(x: box.minX, y: box.minY))
            context.addLine(to: CGPoint(x: box.maxX, y: box.maxY))
            context.move(to: CGPoint(x: box.minX, y: box.maxY))
            context.addLine(to: CGPoint(x: box.maxX, y: box.minY))
        }
        context.strokePath()
        context.restoreGState()
    }
}

@MainActor
final class MarkTool: PressTool {
    static let names = Set(Mark.allCases.map(\.rawValue))

    static var hints: [String] {
        let snap = Platform.tip(
            click: String(localized: "Snaps to printed boxes. Click a placed mark to remove it."),
            tap: String(localized: "Snaps to printed boxes. Tap a placed mark to remove it.")
        )
        return [snap, fields]
    }

    let mark: Mark

    init(_ mark: Mark) {
        self.mark = mark
    }

    func begin(_ hit: PageHit, editor: DocumentEditor) {
        editor.formFiller.end(editor: editor)
        let page = hit.page
        if let existing = Self.mark(at: hit.point, on: page) {
            return editor.remove([existing], name: String(localized: "Delete"))
        }
        let rect = Self.rect(around: hit.point, on: page)
        let author = AnnotationsSettings.shared.author
        guard let added = AnnotationArt.stamp(mark, rect: rect, icon: mark.rawValue, in: editor.doc, author: author) else { return }
        editor.add([added], to: page, name: mark.title)
    }

    static func mark(at point: CGPoint, on page: Page) -> Annot? {
        let probe = CGRect(x: point.x - 2.5, y: point.y - 2.5, width: 5, height: 5)
        return page.annots.last { $0.subtype == "Stamp" && names.contains($0.icon ?? "") && $0.rect.intersects(probe) }
    }

    static func rect(around point: CGPoint, on page: Page) -> CGRect {
        let area = CGRect(x: point.x - 15, y: point.y - 15, width: 30, height: 30).intersection(page.cropBox)
        let found = boxes(in: area, on: page).filter { $0.contains(point) }.min { $0.width * $0.height < $1.width * $1.height }
        let box = found ?? CGRect(x: point.x - 7.5, y: point.y - 7.5, width: 15, height: 15)
        return box.integral.insetBy(dx: -0.5, dy: -0.5)
    }

    static func boxes(in area: CGRect, on page: Page, scale: CGFloat = 4) -> [CGRect] {
        guard !area.isEmpty, let source = CGPDFDocument.open(page.standalone())?.page(at: 1) else { return [] }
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
