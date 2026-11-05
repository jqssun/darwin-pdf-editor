#if os(iOS)
import SwiftUI
import UIKit

@MainActor
final class ReaderContentController: UIViewController {
    let model: ReaderModel
    let bar: BarHost
    let body = UIView()
    private let status = UILabel()
    var shown: UIView?
    var grid: ContactGrid?
    private(set) lazy var loading = Self._spinner()
    weak var editor: DocumentEditor?
    var sheet = false
    var pane: UIViewController?
    private let dock = UIView()
    private let edge = UIView()
    private lazy var span = dock.widthAnchor.constraint(equalToConstant: 0)
    private static let paneWidth: CGFloat = 320

    var isPaneShown = false {
        didSet {
            guard isPaneShown != oldValue else { return }
            if isPaneShown { _dock() }
            span.constant = isPaneShown ? Self.paneWidth : 0
            guard isViewLoaded else { return }
            UIView.animate(withDuration: 0.25) { self.view.layoutIfNeeded() }
        }
    }

    init(model: ReaderModel) {
        self.model = model
        bar = BarHost(rootView: ModeBar(model: model, editor: nil))
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        status.font = .preferredFont(forTextStyle: .caption1)
        status.adjustsFontForContentSizeCategory = true
        status.textColor = .secondaryLabel
        status.lineBreakMode = .byTruncatingTail
        let footer = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterial))
        footer.contentView.addSubview(status)
        addChild(bar)
        bar.view.backgroundColor = .clear
        if #available(iOS 16, *) { bar.sizingOptions = .intrinsicContentSize }
        bar.view.setContentHuggingPriority(.required, for: .vertical)
        bar.view.setContentCompressionResistancePriority(.required, for: .vertical)
        let stack = UIStackView(arrangedSubviews: [bar.view, body, footer])
        stack.axis = .vertical
        stack.spacing = 0
        body.setContentHuggingPriority(.defaultLow, for: .vertical)
        body.clipsToBounds = true
        edge.backgroundColor = .separator
        dock.clipsToBounds = true
        dock.addSubview(edge)
        view.addSubview(stack)
        view.addSubview(dock)
        for item in [stack, dock, edge, status] {
            item.translatesAutoresizingMaskIntoConstraints = false
        }
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: dock.leadingAnchor),
            stack.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            dock.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            dock.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            dock.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            span,
            edge.leadingAnchor.constraint(equalTo: dock.leadingAnchor),
            edge.topAnchor.constraint(equalTo: dock.topAnchor),
            edge.bottomAnchor.constraint(equalTo: dock.bottomAnchor),
            edge.widthAnchor.constraint(equalToConstant: Self._hairline),
            status.leadingAnchor.constraint(equalTo: footer.safeAreaLayoutGuide.leadingAnchor, constant: 10),
            status.trailingAnchor.constraint(lessThanOrEqualTo: footer.safeAreaLayoutGuide.trailingAnchor, constant: -10),
            status.topAnchor.constraint(equalTo: footer.contentView.topAnchor, constant: 6),
            status.bottomAnchor.constraint(equalTo: footer.safeAreaLayoutGuide.bottomAnchor, constant: -6)
        ])
        bar.didMove(toParent: self)
        sync()
    }

    func undock() {
        guard let pane, pane.parent === self else { return }
        isPaneShown = false
        pane.willMove(toParent: nil)
        pane.view.removeFromSuperview()
        pane.removeFromParent()
    }

    private func _dock() {
        guard let pane, pane.parent == nil, pane.presentingViewController == nil else { return }
        addChild(pane)
        pane.view.translatesAutoresizingMaskIntoConstraints = false
        dock.addSubview(pane.view)
        NSLayoutConstraint.activate([
            pane.view.leadingAnchor.constraint(equalTo: edge.trailingAnchor),
            pane.view.widthAnchor.constraint(equalToConstant: Self.paneWidth - Self._hairline),
            pane.view.topAnchor.constraint(equalTo: dock.topAnchor),
            pane.view.bottomAnchor.constraint(equalTo: dock.bottomAnchor)
        ])
        pane.didMove(toParent: self)
    }

    private static var _hairline: CGFloat {
        1 / max(UIScreen.main.scale, 1)
    }

    func _update(status text: String) {
        status.text = text
        view.setNeedsLayout()
    }

    private static func _spinner() -> UIView {
        let spinner = UIActivityIndicatorView(style: .large)
        spinner.startAnimating()
        spinner.sizeToFit()
        spinner.autoresizingMask = [.flexibleLeftMargin, .flexibleRightMargin, .flexibleTopMargin, .flexibleBottomMargin]
        let view = UIView(frame: spinner.frame)
        view.addSubview(spinner)
        return view
    }
}

final class BarHost: UIHostingController<ModeBar> {
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let scale = view.backingScale
        let height = sizeThatFits(in: CGSize(width: view.bounds.width, height: .greatestFiniteMagnitude)).height
        if (height * scale).rounded() != (view.bounds.height * scale).rounded() { view.invalidateIntrinsicContentSize() }
    }
}
#endif
