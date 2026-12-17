#if os(iOS)
import SwiftUI
import UIKit

@MainActor
final class ReaderContentController: UIViewController {
    private static let barHeight: CGFloat = 48
    private static let paneWidth: CGFloat = 320

    let model: ReaderModel
    let bar: UIHostingController<ModeBar>
    let body = UIView()
    var shown: UIView?
    var grid: ContactGrid?
    private(set) lazy var loading = Self._spinner()
    var pane: UIViewController?
    var resized: ((CGFloat) -> Void)?
    private let status = UILabel()
    private let dock = UIView()
    private let edge = UIView()
    private lazy var span = dock.widthAnchor.constraint(equalToConstant: 0)
    private lazy var hairline = edge.widthAnchor.constraint(equalToConstant: 1)
    private(set) var width = CGFloat.infinity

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
        bar = UIHostingController(rootView: ModeBar(model: model, editor: nil))
        super.init(nibName: nil, bundle: nil)
        bar.view.isHidden = true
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
        let height = bar.view.heightAnchor.constraint(equalToConstant: Self.barHeight)
        height.priority = .required - 1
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
        _syncHairline()
        NSLayoutConstraint.activate([
            height,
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
            hairline,
            status.leadingAnchor.constraint(equalTo: footer.safeAreaLayoutGuide.leadingAnchor, constant: 10),
            status.trailingAnchor.constraint(lessThanOrEqualTo: footer.safeAreaLayoutGuide.trailingAnchor, constant: -10),
            status.topAnchor.constraint(equalTo: footer.contentView.topAnchor, constant: 6),
            status.bottomAnchor.constraint(equalTo: footer.safeAreaLayoutGuide.bottomAnchor, constant: -6)
        ])
        bar.didMove(toParent: self)
        sync()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let room = view.bounds.inset(by: view.safeAreaInsets).width
        guard room != width else { return }
        width = room
        resized?(width)
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        if traitCollection.displayScale != previous?.displayScale { _syncHairline() }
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
        dock.insertSubview(pane.view, belowSubview: edge)
        NSLayoutConstraint.activate([
            pane.view.leadingAnchor.constraint(equalTo: dock.leadingAnchor),
            pane.view.widthAnchor.constraint(equalToConstant: Self.paneWidth),
            pane.view.topAnchor.constraint(equalTo: dock.topAnchor),
            pane.view.bottomAnchor.constraint(equalTo: dock.bottomAnchor)
        ])
        pane.didMove(toParent: self)
    }

    private func _syncHairline() {
        hairline.constant = 1 / max(traitCollection.displayScale, 1)
    }

    func _update(status text: String) {
        status.text = text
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
#endif
