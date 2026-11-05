import QuartzCore
#if os(macOS)
import AppKit
#else
import UIKit
#endif

final class FindBubble: PlatformView {
    private let image: CGImage

    init(image: CGImage, frame: CGRect) {
        self.image = image
        super.init(frame: frame)
        #if os(macOS)
        wantsLayer = true
        let shadow = NSShadow()
        shadow.shadowColor = .black.withAlphaComponent(0.35)
        shadow.shadowBlurRadius = 3
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        self.shadow = shadow
        #else
        isUserInteractionEnabled = false
        layer.contents = image
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.35
        layer.shadowRadius = 1.5
        layer.shadowOffset = CGSize(width: 0, height: 1)
        #endif
    }

    required init?(coder: NSCoder) {
        nil
    }

    #if os(macOS)
    override var wantsUpdateLayer: Bool {
        true
    }

    override func updateLayer() {
        layer?.contents = image
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
    #endif

    static func image(_ content: CGImage, overlay: AnnotationOverlay, page: Page, rect: CGRect, scale: CGFloat) -> CGImage? {
        let bounds = CGRect(x: 0, y: 0, width: content.width, height: content.height)
        guard let context = CGContext.render(width: content.width, height: content.height, space: content.colorSpace, alpha: true)
        else { return nil }
        context.addPath(CGPath(roundedRect: bounds, cornerWidth: 4 * scale, cornerHeight: 4 * scale, transform: nil))
        context.clip()
        context.setFillColor(PlatformColor.findHighlight.cgColor)
        context.fill(bounds)
        context.setBlendMode(.multiply)
        context.draw(content, in: bounds)
        overlay.drawAll(page, over: rect, scale: scale, height: bounds.height, in: context)
        return context.makeImage()
    }

    func show() {
        guard let layer = backingLayer else { return }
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
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            #if os(macOS)
            await NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.3
                self?.animator().alphaValue = 0
            }
            self?.removeFromSuperview()
            #else
            UIView.animate(withDuration: 0.3, animations: { self?.alpha = 0 }, completion: { _ in self?.removeFromSuperview() })
            #endif
        }
    }
}
