#if os(macOS)
import AppKit
#else
import UIKit
#endif

@MainActor
final class ContentTextFlow {
    let storage = NSTextStorage()
    let manager = NSLayoutManager()
    let container = NSTextContainer()
    let view: View

    init() {
        storage.addLayoutManager(manager)
        manager.addTextContainer(container)
        view = Self._makeView(container)
        container.lineFragmentPadding = 0
        container.widthTracksTextView = false
        container.heightTracksTextView = false
    }

    static func placement(of block: ContentTextBlock) -> TextPlacement {
        let flow = ContentTextFlow()
        var place = TextPlacement(editing: block)
        flow.reflow(width: place.width, vertical: place.vertical)
        flow.anchor(block, in: &place, zoom: 1)
        return place
    }

    func reflow(width: CGFloat?, vertical: Bool) {
        _orient(vertical)
        container.size = CGSize(width: width ?? 1e6, height: 1e6)
    }

    func anchor(_ block: ContentTextBlock, in place: inout TextPlacement, zoom: CGFloat) {
        storage.setAttributedString(block.attributed().scaled(by: zoom))
        guard let first = block.lines.first else { return }
        let ascent = _baseline(vertical: place.vertical) / zoom
        place.top = first.baseline + ascent
        place.ascent = ascent
    }

    private func _baseline(vertical: Bool) -> CGFloat {
        manager.ensureLayout(for: container)
        guard manager.numberOfGlyphs > 0 else { return (view.typingAttributes[.font] as? PlatformFont)?.ascender ?? 0 }
        let fragment = manager.lineFragmentRect(forGlyphAt: 0, effectiveRange: nil)
        return vertical ? fragment.midY : fragment.minY + manager.location(forGlyphAt: 0).y
    }
}

extension TextPlacement {
    init(editing block: ContentTextBlock) {
        self.init(left: block.frame.minX, top: 0, width: block.frame.width + 2, angle: block.angle, vertical: block.vertical)
    }
}
