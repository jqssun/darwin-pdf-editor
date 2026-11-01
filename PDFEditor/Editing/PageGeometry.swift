import CoreGraphics
import PDFKit

/// page space
struct PageGeometry {
    let toView: CGAffineTransform

    init(page: PDFPage, zoom: CGFloat) {
        toView = page.transform(for: .cropBox)
            .concatenating(CGAffineTransform(a: zoom, b: 0, c: 0, d: -zoom, tx: 0, ty: page.displaySize.height * zoom))
    }

    func viewPoint(_ point: CGPoint) -> CGPoint {
        point.applying(toView)
    }

    func pagePoint(_ point: CGPoint) -> CGPoint {
        point.applying(toView.inverted())
    }

    func viewRect(_ rect: CGRect) -> CGRect {
        rect.applying(toView)
    }

    func pageRect(_ rect: CGRect) -> CGRect {
        rect.applying(toView.inverted())
    }
}

extension PDFPage {
    var displaySize: CGSize {
        bounds(for: .cropBox).applying(transform(for: .cropBox)).size
    }
}

extension CGRect {
    init(corners a: CGPoint, _ b: CGPoint) {
        self.init(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
    }
}
