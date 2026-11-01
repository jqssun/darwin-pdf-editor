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
            return first.type == "FreeText" || (first.type == "Stamp" && first.value(forAnnotationKey: .signType) == nil)
        }
        return _samePage(annotations) && annotations.allSatisfy { $0.type == "FreeText" }
    }

    static func rotate(_ annotations: [PDFAnnotation], _ turn: QuarterTurn, editor: DocumentEditor) {
        guard canRotate(annotations), let page = annotations.first?.page else { return }
        let crop = page.bounds(for: .cropBox)
        let before = annotations.map(Pose.init)
        for annotation in annotations {
            if let styled = annotation as? StyledAnnotation, styled.type == "Stamp", styled.art == nil, StampStyle(styled) == nil {
                styled.art = SnapshotArt(styled)
            }
            annotation.rotation += turn.rawValue
            annotation.bounds = fitted(annotation.bounds.turned(turn.rawValue), in: crop)
        }
        _commit(String(localized: "Rotate"), before: before, after: annotations.map(Pose.init), on: page, editor: editor)
    }

    static func canAlign(_ annotations: [PDFAnnotation]) -> Bool {
        annotations.count > 1 && _samePage(annotations) && annotations.allSatisfy(PointerTool.selectable)
    }

    static func align(_ annotations: [PDFAnnotation], to alignment: AnnotationAlignment, editor: DocumentEditor) {
        guard canAlign(annotations), let page = annotations.first?.page else { return }
        let geometry = PageGeometry(page: page, zoom: 1)
        let targets = aligned(annotations.map { geometry.viewRect($0.bounds) }, to: alignment).map(geometry.pageRect)
        let before = annotations.map(Pose.init)
        for (pose, target) in zip(before, targets) {
            pose.shape.apply(to: pose.annotation, bounds: CGRect(origin: target.origin, size: pose.shape.bounds.size))
        }
        _commit(String(localized: "Align"), before: before, after: annotations.map(Pose.init), on: page, editor: editor)
    }

    static func aligned(_ rects: [CGRect], to alignment: AnnotationAlignment) -> [CGRect] {
        // view space, y down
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

    static func fitted(_ rect: CGRect, in bounds: CGRect) -> CGRect {
        var size = rect.size
        if bounds.width > 0, size.width > bounds.width {
            size = CGSize(width: bounds.width, height: size.height * bounds.width / size.width)
        }
        if bounds.height > 0, size.height > bounds.height {
            size = CGSize(width: size.width * bounds.height / size.height, height: bounds.height)
        }
        let x = min(max(rect.minX, bounds.minX), bounds.maxX - size.width)
        let y = min(max(rect.minY, bounds.minY), bounds.maxY - size.height)
        return CGRect(origin: CGPoint(x: x, y: y), size: size)
    }

    static func canBringToFront(_ annotation: PDFAnnotation) -> Bool {
        guard let annotations = annotation.page?.annotations, let index = annotations.firstIndex(of: annotation) else { return false }
        return index + 1 < annotations.count
    }

    static func canSendToBack(_ annotation: PDFAnnotation) -> Bool {
        annotation.page?.annotations.firstIndex(of: annotation) ?? 0 > 0
    }

    static func order(_ annotation: PDFAnnotation, front: Bool, editor: DocumentEditor) {
        guard front ? canBringToFront(annotation) : canSendToBack(annotation), let page = annotation.page else { return }
        let before = page.annotations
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
        // page only appends, so keep longest prefix already in order and re-add rest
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

    static func menu(for annotations: [PDFAnnotation], editor: DocumentEditor) -> NSMenu? {
        guard let first = annotations.first else { return nil }
        let menu = NSMenu()
        menu.autoenablesItems = false
        if canCrop(annotations) {
            menu.add(String(localized: "Crop Image")) { crop(first, editor: editor) }
        }
        menu.add(String(localized: "Delete")) { editor.pointer.delete(editor: editor) }
        if canRotate(annotations) {
            let rotate = menu.submenu(String(localized: "Rotate"))
            for turn in QuarterTurn.allCases {
                rotate.add(turn.title) { Arrange.rotate(annotations, turn, editor: editor) }
            }
        }
        if canAlign(annotations) {
            let align = menu.submenu(String(localized: "Align"))
            for alignment in AnnotationAlignment.allCases {
                if alignment == .top { align.addItem(.separator()) }
                align.add(alignment.title) { Arrange.align(annotations, to: alignment, editor: editor) }
            }
        }
        if annotations.count == 1 {
            menu.addItem(.separator())
            menu.add(String(localized: "Bring to Front"), enabled: canBringToFront(first)) { order(first, front: true, editor: editor) }
            menu.add(String(localized: "Send to Back"), enabled: canSendToBack(first)) { order(first, front: false, editor: editor) }
        }
        return menu
    }

    private struct Pose {
        let annotation: PDFAnnotation
        let shape: AnnotationShape
        let rotation: Int

        init(_ annotation: PDFAnnotation) {
            self.annotation = annotation
            shape = AnnotationShape(annotation)
            rotation = annotation.rotation
        }

        func restore() {
            annotation.rotation = rotation
            shape.restore(annotation)
        }
    }

    private static func _commit(_ name: String, before: [Pose], after: [Pose], on page: PDFPage, editor: DocumentEditor) {
        editor.perform(
            name,
            on: editor.document.index(for: page),
            change: { _ in after.forEach { $0.restore() } },
            revert: { _ in before.forEach { $0.restore() } }
        )
    }

    private static func _samePage(_ annotations: [PDFAnnotation]) -> Bool {
        let page = annotations.first?.page
        return page != nil && annotations.allSatisfy { $0.page == page }
    }
}

@MainActor
private final class MenuAction: NSObject {
    let run: () -> Void

    init(_ run: @escaping () -> Void) {
        self.run = run
    }

    @objc func fire() {
        run()
    }
}

@MainActor
extension NSMenu {
    @discardableResult
    func add(_ title: String, enabled: Bool = true, _ run: @escaping () -> Void) -> NSMenuItem {
        let action = MenuAction(run)
        let item = NSMenuItem(title: title, action: #selector(MenuAction.fire), keyEquivalent: "")
        item.target = action
        item.representedObject = action
        item.isEnabled = enabled
        addItem(item)
        return item
    }

    func submenu(_ title: String) -> NSMenu {
        let menu = NSMenu(title: title)
        menu.autoenablesItems = false
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = menu
        addItem(item)
        return menu
    }
}
