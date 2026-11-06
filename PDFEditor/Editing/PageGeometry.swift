import CoreGraphics

struct PageGeometry {
    let toView: CGAffineTransform

    init(page: Page, zoom: CGFloat) {
        toView = page.transform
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
        let fit = width > box.width || height > box.height ? size.fitted(in: box).size : size
        let room = CGRect(origin: box.origin, size: CGSize(width: box.width - fit.width, height: box.height - fit.height))
        return CGRect(origin: CGPoint(x: minX, y: minY).clamped(in: room), size: fit)
    }
}

extension CGSize {
    func fitted(in rect: CGRect) -> CGRect {
        let scale = min(rect.width / max(width, 1), rect.height / max(height, 1))
        let fit = CGSize(width: width * scale, height: height * scale)
        return CGRect(x: rect.midX - fit.width / 2, y: rect.midY - fit.height / 2, width: fit.width, height: fit.height)
    }

    func fit(in rect: CGRect) -> CGAffineTransform {
        guard width > 0, height > 0 else { return .identity }
        let fit = fitted(in: rect)
        return CGAffineTransform(translationX: fit.minX, y: fit.minY).scaledBy(x: fit.width / width, y: fit.height / height)
    }
}

extension CGPoint {
    func distance(to other: CGPoint) -> CGFloat {
        hypot(other.x - x, other.y - y)
    }

    func clamped(in box: CGRect) -> CGPoint {
        CGPoint(x: min(max(x, box.minX), box.maxX), y: min(max(y, box.minY), box.maxY))
    }
}
