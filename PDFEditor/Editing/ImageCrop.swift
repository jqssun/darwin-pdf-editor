import SwiftUI

@MainActor
protocol ImageCropDelegate: AnyObject {
    func cropCommitted(_ crop: ImageCrop, editor: DocumentEditor)
    func cropCancelled(_ crop: ImageCrop, editor: DocumentEditor)
    func cropDeleted(_ crop: ImageCrop, editor: DocumentEditor)
}

@MainActor
final class ImageCrop: ObservableObject {
    static let zooms: ClosedRange<CGFloat> = 0.2 ... 5
    static let presets: [CGFloat] = [0.25, 0.5, 0.75, 1, 1.5, 3, 5]

    let index: Int
    private(set) var image: CGRect
    private(set) var area: CGRect
    @Published private(set) var zoom: CGFloat = 1
    weak var delegate: ImageCropDelegate?
    private let initial: CGRect
    private let bounds: CGRect
    private var grab: (drag: FrameDrag, image: CGRect)?
    private var outside = false
    private var dragged = false
    private var beeps = true
    private var closed = false

    init(_ frame: CGRect, on page: Page, index: Int, editor: DocumentEditor) {
        self.index = index
        image = frame
        area = frame
        initial = frame
        bounds = page.cropBox
        let undo = editor.undoManager
        undo.beginUndoGrouping()
        undo.registerUndo(withTarget: self) { [weak editor] crop in
            if let editor { crop.cancel(editor: editor) }
        }
        undo.setActionName(String(localized: "Crop"))
        undo.endUndoGrouping()
    }

    var changed: Bool {
        !Self._same(initial, image) || trimmed
    }

    var trimmed: Bool {
        !Self._same(image, area)
    }

    func grabs(_ hit: PageHit) -> Bool {
        _drag(hit) != nil
    }

    func begin(_ hit: PageHit) {
        dragged = false
        grab = _drag(hit).map { ($0, image) }
        outside = grab == nil && (hit.index != index || !image.contains(hit.point))
    }

    func drag(_ hit: PageHit, editor: DocumentEditor) {
        dragged = true
        guard let grab, hit.index == index else { return }
        let start = grab.drag.start, from = grab.drag.original
        if grab.drag.handle == nil {
            let dx = Self._shift(hit.point.x - start.x, bounds.minX - from.minX, bounds.maxX - from.maxX)
            let dy = Self._shift(hit.point.y - start.y, bounds.minY - from.minY, bounds.maxY - from.maxY)
            area = from.offsetBy(dx: dx, dy: dy)
            image = grab.image.offsetBy(dx: dx, dy: dy)
        } else {
            let limit = image.intersection(bounds)
            area = grab.drag.frame(at: CGPoint(
                x: min(max(hit.point.x, limit.minX), limit.maxX),
                y: min(max(hit.point.y, limit.minY), limit.maxY)
            ))
        }
        editor.preview(page: index)
    }

    func end(_ hit: PageHit, editor: DocumentEditor) {
        grab = nil
        editor.preview(page: index)
        if !dragged, outside { commit(editor: editor) }
    }

    func command(_ key: KeyCommand, editor: DocumentEditor) -> Bool {
        switch key {
        case .newline: commit(editor: editor)
        case .cancel: cancel(editor: editor)
        case .deleteBackward, .deleteForward: delete(editor: editor)
        default: return false
        }
        return true
    }

    func zoom(to value: CGFloat, editor: DocumentEditor) {
        guard value != zoom else { return }
        guard let next = Self.zoomed(image, area, by: value / zoom, within: bounds) else {
            if beeps { Platform.beep() }
            beeps = false
            objectWillChange.send()
            return
        }
        beeps = true
        zoom = value
        (image, area) = next
        editor.preview(page: index)
    }

    static func zoomed(_ image: CGRect, _ area: CGRect, by scale: CGFloat, within bounds: CGRect) -> (image: CGRect, area: CGRect)? {
        let t = CGAffineTransform(translationX: area.midX, y: area.midY).scaledBy(x: scale, y: scale)
            .translatedBy(x: -area.midX, y: -area.midY)
        let next = area.applying(t)
        return bounds.contains(next) ? (image.applying(t), next) : nil
    }

    func commit(editor: DocumentEditor) {
        if close(editor: editor) { delegate?.cropCommitted(self, editor: editor) }
    }

    func cancel(editor: DocumentEditor) {
        if close(editor: editor) { delegate?.cropCancelled(self, editor: editor) }
    }

    func delete(editor: DocumentEditor) {
        if close(editor: editor) { delegate?.cropDeleted(self, editor: editor) }
    }

    @discardableResult
    func close(editor: DocumentEditor) -> Bool {
        guard !closed else { return false }
        closed = true
        editor.undoManager.removeAllActions(withTarget: self)
        return true
    }

    func draw(zoom: CGFloat, in context: CGContext, picture: (CGRect) -> Void) {
        if grab?.drag.handle != nil {
            context.saveGState()
            picture(image)
            context.restoreGState()
            context.fill(image, outside: area, color: PlatformColor.gray.withAlphaComponent(0.5).cgColor)
        }
        context.saveGState()
        context.clip(to: area)
        picture(image)
        context.restoreGState()
        FrameHandle.draw(around: area, zoom: zoom, in: context)
    }

    private static func _shift(_ delta: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
        low <= high ? min(max(delta, low), high) : 0
    }

    private func _drag(_ hit: PageHit) -> FrameDrag? {
        hit.index == index ? FrameDrag(area, at: hit.point, zoom: hit.zoom) : nil
    }

    private static func _same(_ a: CGRect, _ b: CGRect) -> Bool {
        max(abs(a.minX - b.minX), abs(a.minY - b.minY), abs(a.maxX - b.maxX), abs(a.maxY - b.maxY)) < 0.001
    }
}

struct CropControls: View {
    @ObservedObject var crop: ImageCrop
    let editor: DocumentEditor

    var body: some View {
        LabeledContent("Zoom") {
            HStack {
                Slider(value: Binding(get: { crop.zoom }, set: { crop.zoom(to: $0, editor: editor) }), in: ImageCrop.zooms) {
                    Text("Zoom")
                }
                .labelsHidden()
                Menu {
                    ForEach(ImageCrop.presets, id: \.self) { zoom in
                        Button("\(Int(zoom * 100))%") { crop.zoom(to: zoom, editor: editor) }
                    }
                } label: {
                    Text("\(Int((crop.zoom * 100).rounded()))%").monospacedDigit()
                }
            }
        }
        HStack {
            Button("Cancel") { crop.cancel(editor: editor) }.rowButton()
            Button("Done") { crop.commit(editor: editor) }.rowButton()
        }
    }
}
