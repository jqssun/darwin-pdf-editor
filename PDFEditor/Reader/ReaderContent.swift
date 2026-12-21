import SwiftUI

extension ReaderContentController {
    var document: DocumentView? {
        (shown as? DocumentScrollView)?.documentView as? DocumentView
    }

    func sync() {
        guard isViewLoaded else { return }
        if bar.rootView.editor !== model.editor || bar.rootView.sheet != model.contactSheet || bar.rootView.compact != model.compact {
            bar.rootView = ModeBar(
                model: model,
                editor: model.editor,
                sheet: model.contactSheet,
                compact: model.compact,
                onHeight: bar.rootView.onHeight
            )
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
        _update(status: model.statusLine)
    }

    private func _show(_ view: PlatformView) {
        guard view !== shown else { return }
        shown?.removeFromSuperview()
        shown = view
        body.fill(view)
    }
}

struct ModeBar: View {
    let model: ReaderModel
    let editor: DocumentEditor?
    var sheet = false
    var compact = false
    var onHeight: ((CGFloat) -> Void)?

    var body: some View {
        Group {
            if let editor {
                ModeToolbar(editor: editor, sheet: sheet, compact: compact) { [weak model] in model?.showOptions.send(true) }
            }
        }
        .frame(maxWidth: .infinity)
        .environmentObject(model)
        #if os(macOS)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { onHeight?($0) }
        #endif
    }
}
