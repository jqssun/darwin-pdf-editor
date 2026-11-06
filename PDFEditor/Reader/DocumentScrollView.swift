import CoreGraphics
#if os(macOS)
import AppKit
#else
import UIKit
#endif

extension DocumentScrollView {
    var host: DocumentView? {
        documentView as? DocumentView
    }

    var viewportSize: CGSize {
        _inset(bounds.size)
    }

    var viewport: CGRect {
        let clip = clip
        let inset = _insets
        let size = _inset(_area)
        return CGRect(
            x: clip.minX + inset.left / magnification,
            y: clip.minY + inset.top / magnification,
            width: size.width / magnification,
            height: size.height / magnification
        )
    }

    private func _inset(_ size: CGSize) -> CGSize {
        let inset = _insets
        return CGSize(width: size.width - inset.left - inset.right, height: size.height - inset.top - inset.bottom)
    }

    static func reader() -> DocumentScrollView {
        let scroll = DocumentScrollView()
        scroll.backgroundColor = Theme.current.gap
        scroll.documentView = DocumentView(frame: .zero)
        return scroll
    }
}
