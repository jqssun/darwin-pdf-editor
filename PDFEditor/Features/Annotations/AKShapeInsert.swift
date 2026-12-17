import CoreGraphics

@MainActor
extension AKShapes {
    private static var _cascade: [ObjectIdentifier: (page: Int, count: Int)] = [:]

    static func insert(_ shape: ShapeKind, editor: DocumentEditor, settings: AnnotationsSettings) {
        guard let host = editor.host, let spot = host.visibleCenter, let page = editor.doc.page(at: spot.index),
              let visible = host.visibleRect(on: spot.index) else { return }
        let scale: CGFloat = 1
        let size = switch shape {
        case .akRoundedRect: CGSize(width: 200, height: 150)
        case .akSpeechBubble: CGSize(width: 175, height: 131)
        default: CGSize(width: 200, height: 200)
        }
        var rect = _fit(CGSize(width: size.width * scale, height: size.height * scale), in: visible)
        let key = ObjectIdentifier(editor)
        let count = _cascade[key].map { $0.page == page.num ? $0.count : 0 } ?? 0
        _cascade[key] = (page.num, count + 1)
        if count > 0 {
            let geometry = PageGeometry(page: page, zoom: 1)
            let step = CGFloat(count) * scale * 10
            let from = geometry.pagePoint(.zero), to = geometry.pagePoint(CGPoint(x: step, y: step))
            rect = rect.offsetBy(dx: to.x - from.x, dy: to.y - from.y)
        }
        let params = settings[shape.params]
        let kind: AKAnnotation.Kind = switch shape {
        case .akRoundedRect: .rect
        case .akSpeechBubble: .speech
        case .akStar: .star
        default: .polygon
        }
        var model = AKAnnotation(kind)
        model.rectangle = rect
        switch kind {
        case .rect: model.cornerRadius = 20 * scale
        case .speech: model.pointy = CGPoint(x: rect.minX - 10 * scale, y: rect.minY - 10 * scale)
        default: break
        }
        let bounds = AKExtras.bounds(of: model, kind: kind)
        let crop = page.cropBox
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        if !crop.contains(center) {
            let inside = center.clamped(in: crop)
            model.rectangle = rect.offsetBy(dx: inside.x - center.x, dy: inside.y - center.y)
            model.pointy = CGPoint(x: model.pointy.x + inside.x - center.x, y: model.pointy.y + inside.y - center.y)
        }
        let width = params.width
        let annot = Annot.make(shape.isStamp ? "Stamp" : "Square", rect: model.rectangle, in: editor.doc, author: settings.author)
        annot.stroke = params.faded(params.color, kind: shape.params)
        annot.setBorder(width: width)
        if kind == .speech { annot.fill = RGBA(0.901961 * 255, 0.901961 * 255, 0.901961 * 255) }
        AKExtras.place(model, on: annot)
        AnnotationArt.refresh(annot)
        editor.add([annot], to: page, name: shape.title)
        editor.select([annot])
    }

    private static func _fit(_ size: CGSize, in visible: CGRect) -> CGRect {
        let center = CGPoint(x: visible.midX, y: visible.midY)
        let pad: CGFloat = min(visible.width, visible.height) < 20 ? 0 : 5
        let room = visible.insetBy(dx: pad, dy: pad)
        let k = size.width > room.width || size.height > room.height ? min(room.width, room.height) / size.width : 1
        return CGRect(x: center.x - size.width * k / 2, y: center.y - size.height * k / 2, width: size.width * k, height: size.height * k)
    }
}
