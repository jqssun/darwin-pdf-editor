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
    init(corners points: CGPoint...) {
        self.init(bounding: points)
    }

    init(bounding points: some Sequence<CGPoint>) {
        var points = points.makeIterator()
        guard let first = points.next() else {
            self = .zero
            return
        }
        var (minX, minY, maxX, maxY) = (first.x, first.y, first.x, first.y)
        while let point = points.next() {
            (minX, minY, maxX, maxY) = (min(minX, point.x), min(minY, point.y), max(maxX, point.x), max(maxY, point.y))
        }
        self.init(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    var corners: [CGPoint] {
        [CGPoint(x: minX, y: minY), CGPoint(x: maxX, y: minY), CGPoint(x: maxX, y: maxY), CGPoint(x: minX, y: maxY)]
    }

    func clamped(in box: CGRect) -> CGRect {
        var out = self
        if width > box.width || height > box.height {
            out.size = size.fitted(in: box).size
        }
        out.origin.x = min(max(out.minX, box.minX), box.maxX - out.width)
        out.origin.y = min(max(out.minY, box.minY), box.maxY - out.height)
        return out
    }
}

extension CGSize {
    func fitted(in rect: CGRect) -> CGRect {
        let scale = min(rect.width / max(width, 1), rect.height / max(height, 1))
        let fit = CGSize(width: width * scale, height: height * scale)
        return CGRect(x: rect.midX - fit.width / 2, y: rect.midY - fit.height / 2, width: fit.width, height: fit.height)
    }
}

extension CGPoint {
    func distance(to other: CGPoint) -> CGFloat {
        hypot(other.x - x, other.y - y)
    }
}
