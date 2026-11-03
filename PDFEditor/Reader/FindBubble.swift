import AppKit

final class FindBubble: NSView {
    private let image: CGImage

    init(image: CGImage, frame: CGRect) {
        self.image = image
        super.init(frame: frame)
        wantsLayer = true
        let shadow = NSShadow()
        shadow.shadowColor = .black.withAlphaComponent(0.35)
        shadow.shadowBlurRadius = 3
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        self.shadow = shadow
    }

    required init?(coder: NSCoder) {
        nil
    }

    override var wantsUpdateLayer: Bool {
        true
    }

    override func updateLayer() {
        layer?.contents = image
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    static func image(_ content: CGImage, overlay: AnnotationOverlay, page: Page, rect: CGRect, scale: CGFloat) -> CGImage? {
        let bounds = CGRect(x: 0, y: 0, width: content.width, height: content.height)
        guard let context = CGContext(
            data: nil,
            width: content.width,
            height: content.height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: content.colorSpace ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
        ) else { return nil }
        context.addPath(CGPath(roundedRect: bounds, cornerWidth: 4 * scale, cornerHeight: 4 * scale, transform: nil))
        context.clip()
        context.setFillColor(NSColor.findHighlightColor.cgColor)
        context.fill(bounds)
        context.setBlendMode(.multiply)
        context.draw(content, in: bounds)
        context.translateBy(x: 0, y: bounds.height)
        context.scaleBy(x: scale, y: -scale)
        context.translateBy(x: overlay.origin.x - rect.minX, y: overlay.origin.y - rect.minY)
        for multiplied in [false, true] {
            context.saveGState()
            context.setBlendMode(multiplied ? .multiply : .normal)
            overlay.draw(page, multiplied: multiplied, in: context)
            context.restoreGState()
        }
        return context.makeImage()
    }

    func show() {
        guard let layer else { return }
        let size = bounds.size
        let dx = size.width * (0.5 - layer.anchorPoint.x)
        let dy = size.height * (0.5 - layer.anchorPoint.y)
        let pulse = CAKeyframeAnimation(keyPath: "transform")
        pulse.values = [1, 1.3, 1].map { scale in
            let centered = CATransform3DConcat(CATransform3DMakeTranslation(-dx, -dy, 0), CATransform3DMakeScale(scale, scale, 1))
            return NSValue(caTransform3D: CATransform3DConcat(centered, CATransform3DMakeTranslation(dx, dy, 0)))
        }
        pulse.keyTimes = [0, 0.4, 1]
        pulse.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeIn)]
        pulse.duration = 0.25
        layer.add(pulse, forKey: "pulse")
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            await NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.3
                self?.animator().alphaValue = 0
            }
            self?.removeFromSuperview()
        }
    }
}
