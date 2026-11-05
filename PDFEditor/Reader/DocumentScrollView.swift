import CoreGraphics
#if os(macOS)
import AppKit
#else
import UIKit
#endif

extension DocumentScrollView {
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
        #if os(macOS)
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        #endif
        scroll.backgroundColor = Theme.current.gap
        let document = DocumentView(frame: .zero)
        scroll.documentView = document
        scroll.onViewportChange = { [weak document] in
            document?.viewportChanged()
        }
        scroll.onMagnifyStart = { [weak document] in
            document?.model?.cancelFit()
            #if os(iOS)
            document?.touch.selection.hide()
            #endif
        }
        scroll.onMagnifyEnd = { [weak document] in
            document?.magnifyEnded()
        }
        scroll.onDragStart = { [weak document] in
            document?.dragStarted()
        }
        scroll.onMoveEnd = { [weak document] in
            document?.viewportChanged()
        }
        #if os(macOS)
        scroll.onSmartMagnify = { [weak document] point in
            document?.smartMagnify(at: point)
        }
        scroll.onWheel = { [weak document] in
            document?.turnPage(with: $0) == true
        }
        #else
        scroll.onSwipe = { [weak document] in
            document?.turnPage(by: $0) == true
        }
        #endif
        return scroll
    }
}
