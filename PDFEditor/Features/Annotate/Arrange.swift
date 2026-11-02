import AppKit

enum AnnotationAlignment: CaseIterable {
    case left, centerX, right, top, centerY, bottom

    var title: String {
        switch self {
        case .left: String(localized: "Left")
        case .centerX: String(localized: "Center Horizontally")
        case .right: String(localized: "Right")
        case .top: String(localized: "Top")
        case .centerY: String(localized: "Center Vertically")
        case .bottom: String(localized: "Bottom")
        }
    }
}

enum QuarterTurn: Int, CaseIterable {
    case left = 90
    case right = -90
    case half = 180

    var title: String {
        switch self {
        case .left: String(localized: "90° Left")
        case .right: String(localized: "90° Right")
        case .half: String(localized: "180°")
        }
    }
}

@MainActor
enum Arrange {
    static func canRotate(_ annots: [Annot]) -> Bool {
        guard let first = annots.first else { return false }
        if annots.count == 1 {
            return first.subtype == "FreeText" || (first.subtype == "Stamp" && !first.isSignature)
        }
        return _samePage(annots) && annots.allSatisfy { $0.subtype == "FreeText" }
    }

    static func rotate(_ annots: [Annot], _ turn: QuarterTurn, editor: DocumentEditor) {
        guard canRotate(annots), let crop = annots.first?.page?.cropBox else { return }
        editor.perform(String(localized: "Rotate")) {
            for annot in annots {
                let next = annot.rect.turned(turn.rawValue).clamped(in: crop)
                if AnnotationArt.drawer(for: annot) == nil, let form = annot.appearance {
                    _turn(form, of: annot, by: turn.rawValue, into: next)
                }
                annot.rotation += turn.rawValue
                annot.rect = next
            }
        }
    }

    private static func _turn(_ form: PDFValue, of annot: Annot, by degrees: Int, into next: CGRect) {
        let rect = annot.rect
        guard let place = Appearance.placement(of: form, in: annot.store, onto: rect) else { return }
        let turned = rect.turned(degrees)
        let spin = CGAffineTransform(translationX: -rect.midX, y: -rect.midY)
            .concatenating(CGAffineTransform(rotationAngle: CGFloat(degrees) * .pi / 180))
            .concatenating(CGAffineTransform(translationX: rect.midX, y: rect.midY))
        let fit = CGAffineTransform(translationX: -turned.minX, y: -turned.minY)
            .concatenating(CGAffineTransform(scaleX: next.width / max(turned.width, 1e-6), y: next.height / max(turned.height, 1e-6)))
            .concatenating(CGAffineTransform(translationX: next.minX, y: next.minY))
        annot.setAppearance(Appearance.wrapping([(form, place.concatenating(spin).concatenating(fit))], rect: next, in: annot.store))
    }

    static func canAlign(_ annots: [Annot]) -> Bool {
        annots.count > 1 && _samePage(annots) && annots.allSatisfy(PointerTool.selectable)
    }

    static func align(_ annots: [Annot], to alignment: AnnotationAlignment, editor: DocumentEditor) {
        guard canAlign(annots), let page = annots.first?.page else { return }
        let geometry = PageGeometry(page: page, zoom: 1)
        let targets = aligned(annots.map { geometry.viewRect($0.rect) }, to: alignment).map(geometry.pageRect)
        editor.perform(String(localized: "Align")) {
            for (annot, target) in zip(annots, targets) {
                let shape = AnnotationShape(annot)
                shape.apply(to: annot, bounds: CGRect(origin: target.origin, size: shape.bounds.size))
            }
        }
    }

    static func aligned(_ rects: [CGRect], to alignment: AnnotationAlignment) -> [CGRect] {
        let union = rects.reduce(CGRect.null) { $0.union($1) }
        return rects.map { rect in
            var moved = rect
            switch alignment {
            case .left: moved.origin.x = union.minX
            case .centerX: moved.origin.x = union.midX - rect.width / 2
            case .right: moved.origin.x = union.maxX - rect.width
            case .top: moved.origin.y = union.minY
            case .centerY: moved.origin.y = union.midY - rect.height / 2
            case .bottom: moved.origin.y = union.maxY - rect.height
            }
            return moved
        }
    }

    static func canBringToFront(_ annot: Annot) -> Bool {
        guard let stack = annot.page.map(_stack), let index = stack.firstIndex(of: annot) else { return false }
        return index + 1 < stack.count
    }

    static func canSendToBack(_ annot: Annot) -> Bool {
        annot.page.map(_stack)?.firstIndex(of: annot) ?? 0 > 0
    }

    static func order(_ annot: Annot, front: Bool, editor: DocumentEditor) {
        guard front ? canBringToFront(annot) : canSendToBack(annot), let page = annot.page else { return }
        editor.perform(front ? String(localized: "Bring to Front") : String(localized: "Send to Back")) {
            page.remove(annot)
            page.insert(annot, at: front ? nil : 0)
        }
    }

    static func canCrop(_ annots: [Annot]) -> Bool {
        annots.count == 1 && annots.first.map(ImageStamp.isImage) == true
    }

    static func crop(_ annot: Annot, editor: DocumentEditor) {
        guard canCrop([annot]), let index = annot.page?.index, let tool = CropTool(annot, index: index, editor: editor) else { return }
        if editor.mode != .annotate {
            editor.choose(.annotate)
        }
        editor.use(tool)
        editor.redraw(page: tool.crop.index)
    }

    static func items(for annots: [Annot], editor: DocumentEditor) -> [MenuNode] {
        let single = annots.count == 1 ? annots.first : nil
        return [
            .action(String(localized: "Crop Image"), enabled: canCrop(annots)) { single.map { crop($0, editor: editor) } },
            .action(String(localized: "Delete"), enabled: !annots.isEmpty) { editor.pointer.delete(editor: editor) },
            rotateItem(annots, editor: editor),
            alignItem(annots, editor: editor),
            .divider
        ] + orderItems(single, editor: editor)
    }

    static func rotateItem(_ annots: [Annot], editor: DocumentEditor) -> MenuNode {
        .submenu(String(localized: "Rotate"), enabled: canRotate(annots), QuarterTurn.allCases.map { turn in
            .action(turn.title) { rotate(annots, turn, editor: editor) }
        })
    }

    static func alignItem(_ annots: [Annot], editor: DocumentEditor) -> MenuNode {
        .submenu(String(localized: "Align"), enabled: canAlign(annots), AnnotationAlignment.allCases.flatMap { alignment in
            (alignment == .top ? [MenuNode.divider] : []) + [.action(alignment.title) { align(annots, to: alignment, editor: editor) }]
        })
    }

    static func orderItems(_ annot: Annot?, editor: DocumentEditor) -> [MenuNode] {
        [
            .action(String(localized: "Bring to Front"), enabled: annot.map(canBringToFront) ?? false) {
                annot.map { order($0, front: true, editor: editor) }
            },
            .action(String(localized: "Send to Back"), enabled: annot.map(canSendToBack) ?? false) {
                annot.map { order($0, front: false, editor: editor) }
            }
        ]
    }

    private static func _stack(_ page: Page) -> [Annot] {
        page.annots.filter { $0.subtype != "Popup" }
    }

    private static func _samePage(_ annots: [Annot]) -> Bool {
        let page = annots.first?.page
        return page != nil && annots.allSatisfy { $0.page == page }
    }
}
