#if os(macOS)
import AppKit
import SwiftUI

@MainActor
final class ReaderContentController: NSViewController {
    let model: ReaderModel
    let bar: NSHostingView<ModeBar>
    let body = NSView()
    private let status = NSTextField(labelWithString: "")
    var shown: NSView?
    var grid: ContactGrid?
    private(set) lazy var loading = Self._spinner()

    init(model: ReaderModel) {
        self.model = model
        bar = NSHostingView(rootView: ModeBar(model: model, editor: nil))
        bar.sizingOptions = []
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    override func loadView() {
        status.font = .preferredFont(forTextStyle: .caption1)
        status.textColor = .secondaryLabelColor
        status.lineBreakMode = .byTruncatingTail
        let footer = NSVisualEffectView()
        footer.material = .titlebar
        footer.blendingMode = .withinWindow
        footer.addSubview(status)
        let stack = NSStackView(views: [bar, body, footer])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 0
        body.setContentHuggingPriority(.defaultLow, for: .vertical)
        let view = NSView()
        view.addSubview(stack)
        for item in [stack, status] {
            item.translatesAutoresizingMaskIntoConstraints = false
        }
        let height = bar.heightAnchor.constraint(equalToConstant: 0)
        bar.rootView.onHeight = { [weak height] in height?.constant = $0 }
        NSLayoutConstraint.activate([
            height,
            stack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            status.leadingAnchor.constraint(equalTo: footer.safeAreaLayoutGuide.leadingAnchor, constant: 10),
            status.trailingAnchor.constraint(lessThanOrEqualTo: footer.safeAreaLayoutGuide.trailingAnchor, constant: -10),
            status.topAnchor.constraint(equalTo: footer.topAnchor, constant: 6),
            status.bottomAnchor.constraint(equalTo: footer.bottomAnchor, constant: -6)
        ] + stack.arrangedSubviews.map { $0.widthAnchor.constraint(equalTo: stack.widthAnchor) })
        self.view = view
        sync()
    }

    func _update(status text: String) {
        status.stringValue = text
    }

    private static func _spinner() -> NSView {
        let spinner = NSProgressIndicator()
        spinner.style = .spinning
        spinner.startAnimation(nil)
        spinner.sizeToFit()
        spinner.autoresizingMask = [.minXMargin, .maxXMargin, .minYMargin, .maxYMargin]
        let view = NSView(frame: spinner.frame)
        view.addSubview(spinner)
        return view
    }
}
#endif
