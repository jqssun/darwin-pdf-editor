#if os(macOS)
import AppKit
#else
import UIKit
#endif

struct RedactOverlay {
    let page: Page
    let regions: [(box: CGRect, angle: CGFloat)]
    let text: String
    let look: DefaultAppearance
    let quadding: Int
    let repeats: Bool

    init?(_ mark: Annot) {
        guard let page = mark.page, mark.value("RO") == .null, let text = mark.value("OverlayText").text, !text.isEmpty else { return nil }
        self.page = page
        let upright = CGFloat(page.rotation) * .pi / 180
        regions = mark.quads.isEmpty ? [Self._region(mark.rect.corners, angle: upright)] : mark.quads.map { quad in
            let along = CGPoint(x: quad.points[1].x - quad.points[0].x, y: quad.points[1].y - quad.points[0].y)
            return Self._region(quad.points, angle: atan2(along.y, along.x))
        }
        self.text = text
        look = DefaultAppearance(mark.value("DA").text ?? "")
        quadding = min(max(mark.value("Q").int ?? 0, 0), 2)
        repeats = mark.value("Repeat") == .bool(true)
    }

    static func draw(_ overlays: [RedactOverlay], on page: Page) throws {
        try ContentEditing.texts(overlays.flatMap { overlay in overlay.regions.map(overlay._edit) }, in: PageContent(page: page))
    }

    private static func _region(_ points: [CGPoint], angle: CGFloat) -> (box: CGRect, angle: CGFloat) {
        (CGRect(bounding: points.map { $0.applying(CGAffineTransform(rotationAngle: -angle)) }), angle)
    }

    private func _edit(_ region: (box: CGRect, angle: CGFloat)) -> (text: NSAttributedString, block: ContentTextBlock?, place: TextPlacement) {
        let box = region.box
        let size = look.size > 0 ? look.size : _fitted(box)
        let style = NSMutableParagraphStyle()
        style.alignment = [.left, .center, .right][quadding]
        let attrs: [NSAttributedString.Key: Any] = [.font: _font(size), .foregroundColor: look.color.platform, .paragraphStyle: style]
        let typed = NSAttributedString(string: repeats ? _tiled(box, attrs: attrs, size: size) : text, attributes: attrs)
        let height = ContentEditing.size(of: typed, width: box.width).height
        return (typed, nil, TextPlacement(left: box.minX, top: repeats ? box.maxY : box.midY + height / 2, width: box.width, angle: region.angle))
    }

    private func _font(_ size: CGFloat) -> PlatformFont {
        look.font(size: size, resources: page.doc.store.lookup(page.doc.acroForm, "DR"), in: page.doc.store)
    }

    private func _fitted(_ box: CGRect) -> CGFloat {
        let size = max(box.height * 0.7, 1)
        let width = ContentEditing.size(of: NSAttributedString(string: text, attributes: [.font: _font(size)]), width: nil).width
        return width > box.width ? max(size * box.width / width, 1) : size
    }

    private func _tiled(_ box: CGRect, attrs: [NSAttributedString.Key: Any], size: CGFloat) -> String {
        let one = ContentEditing.size(of: NSAttributedString(string: text + " ", attributes: attrs), width: nil)
        let row = String(repeating: text + " ", count: max(Int(box.width / max(one.width, 1)), 1)).trimmingCharacters(in: .whitespaces)
        return Array(repeating: row, count: max(Int(box.height / max(one.height, size)), 1)).joined(separator: "\n")
    }
}
