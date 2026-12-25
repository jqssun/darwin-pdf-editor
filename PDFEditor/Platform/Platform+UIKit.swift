#if os(iOS)
import SwiftUI
import UIKit

typealias PlatformView = UIView
typealias PlatformResponder = UIResponder
typealias PlatformColor = UIColor
typealias PlatformFont = UIFont
typealias PlatformImage = UIImage
typealias PlatformBezierPath = UIBezierPath
typealias PlatformViewRepresentable = UIViewRepresentable
typealias PlatformEdgeInsets = UIEdgeInsets
typealias Presenter = UIViewController

class LayerView: UIView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        isUserInteractionEnabled = false
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        if traitCollection.hasDifferentColorAppearance(comparedTo: previous) { setNeedsDisplay() }
    }
}

extension CGContext {
    static var current: CGContext? {
        UIGraphicsGetCurrentContext()
    }
}

extension UIView {
    var backingScale: CGFloat {
        window?.screen.scale ?? traitCollection.displayScale
    }

    var isOnScreen: Bool {
        guard let state = window?.windowScene?.activationState else { return false }
        return state == .foregroundActive || state == .foregroundInactive
    }

    var needsDisplay: Bool {
        get { layer.needsDisplay() }
        set { if newValue { setNeedsDisplay() } }
    }

    func fill(_ child: UIView) {
        child.frame = bounds
        child.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(child)
    }

    @discardableResult
    func scrollToVisible(_ rect: CGRect) -> Bool {
        let document = sequence(first: superview, next: { $0?.superview }).lazy.compactMap { $0 as? DocumentView }.first
        guard let document, let scroller = document.scroller else { return false }
        scroller.reveal(convert(rect, to: document))
        return true
    }
}

final class SizingHost<Content: View>: UIHostingController<Content> {
    enum Sizing {
        case preferredContentSize
        case intrinsicContentSize
    }

    private let sizing: Sizing

    init(rootView: Content, sizing: Sizing) {
        self.sizing = sizing
        super.init(rootView: rootView)
        guard #available(iOS 16, *) else { return }
        sizingOptions = sizing == .preferredContentSize ? .preferredContentSize : .intrinsicContentSize
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard #unavailable(iOS 16) else { return }
        switch sizing {
        case .preferredContentSize:
            let size = sizeThatFits(in: view.bounds.size)
            if preferredContentSize != size { preferredContentSize = size }
        case .intrinsicContentSize:
            let scale = view.backingScale
            let pixels = { (size: CGSize) in CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded()) }
            let size = sizeThatFits(in: CGSize(width: view.bounds.width, height: .greatestFiniteMagnitude))
            if pixels(size) != pixels(view.bounds.size) { view.invalidateIntrinsicContentSize() }
        }
    }
}

final class HostingView<Content: View>: UIView {
    private let host: SizingHost<Content>

    init(rootView: Content) {
        host = SizingHost(rootView: rootView, sizing: .intrinsicContentSize)
        super.init(frame: .zero)
        if #available(iOS 16.4, *) { host.safeAreaRegions = [] }
        host.view.backgroundColor = .clear
        host.view.translatesAutoresizingMaskIntoConstraints = false
        addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: trailingAnchor),
            host.view.topAnchor.constraint(equalTo: topAnchor),
            host.view.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    required init?(coder: NSCoder) {
        nil
    }
}

enum Platform {
    @MainActor
    static func beep() {
        UINotificationFeedbackGenerator().notificationOccurred(.error)
    }

    @MainActor
    static func open(_ url: URL) {
        UIApplication.shared.open(url)
    }
}

extension UIColor {
    static var accent: UIColor {
        .tintColor
    }

    static var selectedTextBackground: UIColor {
        UIColor(red: 0.8, green: 0.87, blue: 0.97, alpha: 1)
    }

    var light: CGColor {
        resolvedColor(with: UITraitCollection(userInterfaceStyle: .light)).cgColor
    }
}

extension CGColor {
    var platform: UIColor {
        UIColor(cgColor: self)
    }
}

extension Color {
    static var separator: Color {
        Color(uiColor: .separator)
    }
}
#endif
