import SwiftUI

extension ReaderContentController {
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

    var body: some View {
        Group {
            if let editor { ModeToolbar(editor: editor, sheet: sheet) }
        }
        .frame(maxWidth: .infinity)
        .environmentObject(model)
    }
}
