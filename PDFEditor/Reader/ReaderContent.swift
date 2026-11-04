import AppKit
import SwiftUI

@MainActor
final class ReaderContentController: NSViewController {
    private let model: ReaderModel
    private let bar: NSHostingView<ModeBar>
    private let body = NSView()
    private let status = NSTextField(labelWithString: "")
    private var shown: NSView?
    private var grid: ContactGrid?
    private lazy var loading = Self._spinner()
    private weak var editor: DocumentEditor?
    private var sheet = false

    init(model: ReaderModel) {
        self.model = model
        bar = NSHostingView(rootView: ModeBar(model: model, editor: nil))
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
        NSLayoutConstraint.activate([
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

    var document: DocumentView? {
        (shown as? DocumentScrollView)?.documentView as? DocumentView
    }

    func sync() {
        guard isViewLoaded else { return }
        if model.editor !== editor || model.contactSheet != sheet {
            editor = model.editor
            sheet = model.contactSheet
            bar.rootView = ModeBar(model: model, editor: editor, sheet: sheet)
        }
        if model.file == nil {
            grid = nil
            _show(loading)
        } else if model.contactSheet, model.editor != nil {
            let grid = grid ?? ContactGrid()
            self.grid = grid
            _show(grid.scroll)
            grid.sync(model)
        } else {
            grid = nil
            let scroll = shown as? DocumentScrollView ?? DocumentScrollView.reader()
            _show(scroll)
            (scroll.documentView as? DocumentView)?.sync(to: model)
        }
        status.stringValue = model.statusLine
    }

    private func _show(_ view: NSView) {
        guard view !== shown else { return }
        shown?.removeFromSuperview()
        shown = view
        view.frame = body.bounds
        view.autoresizingMask = [.width, .height]
        body.addSubview(view)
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

struct ModeBar: View {
    let model: ReaderModel
    let editor: DocumentEditor?
    var sheet = false

    var body: some View {
        Group {
            if let editor { ModeToolbar(editor: editor, sheet: sheet) }
        }
        .frame(maxWidth: .infinity)
        .environmentObject(model)
    }
}
