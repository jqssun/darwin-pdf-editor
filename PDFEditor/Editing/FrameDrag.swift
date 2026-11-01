import AppKit

enum FrameHandle: CaseIterable {
    case minXMinY, midXMinY, maxXMinY, maxXMidY, maxXMaxY, midXMaxY, minXMaxY, minXMidY

    static func at(_ point: CGPoint, around frame: CGRect, zoom: CGFloat) -> FrameHandle? {
        allCases.first { $0.rect(around: frame, zoom: zoom).insetBy(dx: -2 / zoom, dy: -2 / zoom).contains(point) }
    }

    static func draw(around frame: CGRect, zoom: CGFloat, in context: CGContext, handles: Bool = true) {
        context.setStrokeColor(NSColor.controlAccentColor.cgColor)
        context.setLineWidth(1 / zoom)
        context.stroke(frame)
        guard handles else { return }
        context.setFillColor(NSColor.white.cgColor)
        for handle in allCases {
            let rect = handle.rect(around: frame, zoom: zoom)
            context.fill(rect)
            context.stroke(rect)
        }
    }

    func rect(around frame: CGRect, zoom: CGFloat) -> CGRect {
        let size = 7 / zoom
        let x = switch self {
        case .minXMinY, .minXMidY, .minXMaxY: frame.minX
        case .midXMinY, .midXMaxY: frame.midX
        case .maxXMinY, .maxXMidY, .maxXMaxY: frame.maxX
        }
        let y = switch self {
        case .minXMinY, .midXMinY, .maxXMinY: frame.minY
        case .minXMidY, .maxXMidY: frame.midY
        case .minXMaxY, .midXMaxY, .maxXMaxY: frame.maxY
        }
        return CGRect(x: x - size / 2, y: y - size / 2, width: size, height: size)
    }

    func resize(_ frame: CGRect, to point: CGPoint) -> CGRect {
        var minX = frame.minX, maxX = frame.maxX, minY = frame.minY, maxY = frame.maxY
        switch self {
        case .minXMinY, .minXMidY, .minXMaxY: minX = point.x
        case .maxXMinY, .maxXMidY, .maxXMaxY: maxX = point.x
        default: break
        }
        switch self {
        case .minXMinY, .midXMinY, .maxXMinY: minY = point.y
        case .minXMaxY, .midXMaxY, .maxXMaxY: maxY = point.y
        default: break
        }
        return CGRect(x: min(minX, maxX), y: min(minY, maxY), width: max(abs(maxX - minX), 1), height: max(abs(maxY - minY), 1))
    }

    /// scale uniformly from opposite corner
    func resizeKeepingAspect(_ frame: CGRect, to point: CGPoint) -> CGRect {
        let free = resize(frame, to: point)
        guard frame.width > 0, frame.height > 0, ![.midXMinY, .maxXMidY, .midXMaxY, .minXMidY].contains(self) else { return free }
        let scale = max(free.width / frame.width, free.height / frame.height)
        let size = CGSize(width: frame.width * scale, height: frame.height * scale)
        let x = [.minXMinY, .minXMaxY].contains(self) ? frame.maxX - size.width : frame.minX
        let y = [.minXMinY, .maxXMinY].contains(self) ? frame.maxY - size.height : frame.minY
        return CGRect(origin: CGPoint(x: x, y: y), size: size)
    }
}

struct FrameDrag {
    let original: CGRect
    let start: CGPoint
    let handle: FrameHandle?

    init(_ original: CGRect, start: CGPoint, handle: FrameHandle? = nil) {
        self.original = original
        self.start = start
        self.handle = handle
    }

    init?(_ frame: CGRect, at point: CGPoint, zoom: CGFloat) {
        if let handle = FrameHandle.at(point, around: frame, zoom: zoom) {
            self.init(frame, start: point, handle: handle)
        } else if frame.contains(point) {
            self.init(frame, start: point)
        } else {
            return nil
        }
    }

    var name: String {
        handle == nil ? String(localized: "Move") : String(localized: "Resize")
    }

    func frame(at point: CGPoint, keepingAspect: Bool = false) -> CGRect {
        guard let handle else { return original.offsetBy(dx: point.x - start.x, dy: point.y - start.y) }
        return keepingAspect ? handle.resizeKeepingAspect(original, to: point) : handle.resize(original, to: point)
    }
}
