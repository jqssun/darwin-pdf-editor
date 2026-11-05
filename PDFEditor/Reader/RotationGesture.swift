#if os(macOS)
import AppKit

@MainActor
final class RotationGesture: NSRotationGestureRecognizer, NSGestureRecognizerDelegate {
    private var turning: (index: Int, view: PageView)?
    private var spinning: [Annot] = []
    private var angle: CGFloat = 0

    init() {
        super.init(target: nil, action: nil)
        target = self
        action = #selector(_rotate)
        delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    func gestureRecognizerShouldBegin(_ recognizer: NSGestureRecognizer) -> Bool {
        (view as? DocumentView)?.editor != nil
    }

    @objc private func _rotate() {
        guard let host = view as? DocumentView, !host.isZooming else { return }
        switch state {
        case .began: _begin(at: location(in: host), in: host)
        case .changed: _turn(to: rotationInDegrees, in: host)
        case .ended: _commit(host)
        case .cancelled: _finish(host)
        default: break
        }
    }

    private func _begin(at point: CGPoint, in host: DocumentView) {
        _finish(host)
        guard let page = host.page(near: point), let editor = host.editor else { return }
        angle = 0
        let picked = editor.pointer.selection.filter { $0.page?.index == page.spot.index && Rotation.free($0) }
        if picked.contains(where: { $0.akFrame.contains($0.akLocal(page.spot.point)) }) {
            editor.pointer.endEditing()
            editor.begin()
            spinning = picked
            return
        }
        page.view.layer?.zPosition = 1
        turning = (page.spot.index, page.view)
    }

    private func _turn(to degrees: CGFloat, in host: DocumentView) {
        if let editor = host.editor, let page = spinning.first?.page, let index = page.index {
            let delta = (degrees - angle) * .pi / 180
            angle = degrees
            spinning.forEach { Rotation.turn($0, by: delta, crop: page.cropBox) }
            return editor.redraw(page: index)
        }
        guard let layer = turning?.view.layer else { return }
        angle = degrees
        let size = layer.bounds.size
        let spin = CGAffineTransform(translationX: size.width / 2, y: size.height / 2)
            .rotated(by: -degrees * .pi / 180)
            .translatedBy(x: -size.width / 2, y: -size.height / 2)
        _apply(spin, to: layer)
    }

    private func _commit(_ host: DocumentView) {
        guard let index = turning?.index else { return _finish(host) }
        let limit = UserDefaults.standard.float(forKey: "NSRotationThreshold")
        let threshold = CGFloat(limit > 0 ? limit : 20)
        let turn = angle > threshold ? -90 : angle < -threshold ? 90 : 0
        _finish(host)
        guard turn != 0, let editor = host.editor, let page = editor.doc.page(at: index) else { return }
        PageTools.rotate(
            [page],
            by: turn,
            name: turn < 0 ? String(localized: "Rotate Left") : String(localized: "Rotate Right"),
            editor: editor
        )
    }

    private func _finish(_ host: DocumentView) {
        if !spinning.isEmpty {
            spinning = []
            host.editor?.commit(String(localized: "Rotation"))
        }
        guard let layer = turning?.view.layer else { return }
        _apply(.identity, to: layer)
        layer.zPosition = 0
        turning = nil
    }

    private func _apply(_ transform: CGAffineTransform, to layer: CALayer) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.setAffineTransform(transform)
        CATransaction.commit()
    }
}
#endif
