import AppKit
import PDFKit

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
    static func canRotate(_ annotations: [PDFAnnotation]) -> Bool {
        guard let first = annotations.first else { return false }
        if annotations.count == 1 {
            return first.type == "FreeText" || (first.type == "Stamp" && !first.isSignature)
        }
        return _samePage(annotations) && annotations.allSatisfy { $0.type == "FreeText" }
    }

    static func rotate(_ annotations: [PDFAnnotation], _ turn: QuarterTurn, editor: DocumentEditor) {
        guard canRotate(annotations), let page = annotations.first?.page else { return }
        let crop = page.bounds(for: .cropBox)
        editor.reshape(annotations, on: editor.document.index(for: page), name: String(localized: "Rotate")) {
            for annotation in annotations {
                if let styled = annotation as? StyledAnnotation, styled.type == "Stamp", styled.art == nil, StampStyle(styled) == nil {
                    styled.art = SnapshotArt(styled)
                }
                annotation.rotation += turn.rawValue
                annotation.bounds = annotation.bounds.turned(turn.rawValue).clamped(in: crop)
            }
        }
    }

    static func canAlign(_ annotations: [PDFAnnotation]) -> Bool {
        annotations.count > 1 && _samePage(annotations) && annotations.allSatisfy(PointerTool.selectable)
    }

    static func align(_ annotations: [PDFAnnotation], to alignment: AnnotationAlignment, editor: DocumentEditor) {
        guard canAlign(annotations), let page = annotations.first?.page else { return }
        let geometry = PageGeometry(page: page, zoom: 1)
        let targets = aligned(annotations.map { geometry.viewRect($0.bounds) }, to: alignment).map(geometry.pageRect)
        editor.reshape(annotations, on: editor.document.index(for: page), name: String(localized: "Align")) {
            for (annotation, target) in zip(annotations, targets) {
                let shape = AnnotationShape(annotation)
                shape.apply(to: annotation, bounds: CGRect(origin: target.origin, size: shape.bounds.size))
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

    static func canBringToFront(_ annotation: PDFAnnotation) -> Bool {
        guard let stack = annotation.page.map(_stack), let index = stack.firstIndex(of: annotation) else { return false }
        return index + 1 < stack.count
    }

    static func canSendToBack(_ annotation: PDFAnnotation) -> Bool {
        annotation.page.map(_stack)?.firstIndex(of: annotation) ?? 0 > 0
    }

    static func order(_ annotation: PDFAnnotation, front: Bool, editor: DocumentEditor) {
        guard front ? canBringToFront(annotation) : canSendToBack(annotation), let page = annotation.page else { return }
        let before = _stack(page)
        let rest = before.filter { $0 !== annotation }
        let after = front ? rest + [annotation] : [annotation] + rest
        editor.perform(
            front ? String(localized: "Bring to Front") : String(localized: "Send to Back"),
            on: editor.document.index(for: page),
            change: { _ in arrange(page, after) },
            revert: { _ in arrange(page, before) }
        )
    }

    static func arrange(_ page: PDFPage, _ order: [PDFAnnotation]) {
        let current = page.annotations
        var last = -1
        var kept = 0
        for annotation in order {
            guard let index = current.firstIndex(of: annotation), index > last else { break }
            last = index
            kept += 1
        }
        let moved = Array(order[kept...])
        moved.forEach(page.removeAnnotation)
        moved.forEach(page.addAnnotation)
    }

    static func canCrop(_ annotations: [PDFAnnotation]) -> Bool {
        annotations.count == 1 && annotations.first.map(ImageStamp.isImage) == true
    }

    static func crop(_ annotation: PDFAnnotation, editor: DocumentEditor) {
        guard canCrop([annotation]), let page = annotation.page,
              let tool = CropTool(annotation, index: editor.document.index(for: page), editor: editor) else { return }
        if editor.mode != .annotate {
            editor.choose(.annotate)
        }
        editor.use(tool)
        editor.redraw(page: tool.crop.index)
    }

    static func items(for annotations: [PDFAnnotation], editor: DocumentEditor) -> [MenuNode] {
        let single = annotations.count == 1 ? annotations.first : nil
        return [
            .action(String(localized: "Crop Image"), enabled: canCrop(annotations)) { single.map { crop($0, editor: editor) } },
            .action(String(localized: "Delete"), enabled: !annotations.isEmpty) { editor.pointer.delete(editor: editor) },
            .submenu(String(localized: "Rotate"), enabled: canRotate(annotations), QuarterTurn.allCases.map { turn in
                .action(turn.title) { rotate(annotations, turn, editor: editor) }
            }),
            .submenu(String(localized: "Align"), enabled: canAlign(annotations), AnnotationAlignment.allCases.flatMap { alignment in
                (alignment == .top ? [MenuNode.divider] : []) +
                    [.action(alignment.title) { align(annotations, to: alignment, editor: editor) }]
            }),
            .divider,
            .action(String(localized: "Bring to Front"), enabled: single.map(canBringToFront) ?? false) {
                single.map { order($0, front: true, editor: editor) }
            },
            .action(String(localized: "Send to Back"), enabled: single.map(canSendToBack) ?? false) {
                single.map { order($0, front: false, editor: editor) }
            }
        ]
    }

    static func menu(for annotations: [PDFAnnotation], editor: DocumentEditor) -> NSMenu? {
        annotations.isEmpty ? nil : NSMenu(nodes: items(for: annotations, editor: editor))
    }

    /// popups left out since pdfkit moves them with their parent
    private static func _stack(_ page: PDFPage) -> [PDFAnnotation] {
        page.annotations.filter { $0.type != "Popup" }
    }

    private static func _samePage(_ annotations: [PDFAnnotation]) -> Bool {
        let page = annotations.first?.page
        return page != nil && annotations.allSatisfy { $0.page == page }
    }
}
