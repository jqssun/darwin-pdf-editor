import CoreGraphics

@MainActor
final class FillTool: PageTool {
    var cursor: Cursor {
        .arrow
    }

    func hover(_ hit: PageHit?, editor: DocumentEditor) -> Cursor? {
        if editor.formFiller.isPressing { return .pointingHand }
        guard let hit, let widget = FormFiller.widget(at: hit.point, on: hit.page) else { return nil }
        return widget.field.kind == .text ? .iBeam : .pointingHand
    }

    func begin(_ hit: PageHit, editor: DocumentEditor) {
        let filler = editor.formFiller
        guard let widget = FormFiller.widget(at: hit.point, on: hit.page) else { return filler.end(editor: editor) }
        if widget.field.kind?.actsOnRelease == true {
            filler.press(widget, editor: editor)
        } else {
            filler.click(widget, editor: editor)
        }
    }

    func drag(_ hit: PageHit, editor: DocumentEditor) {
        editor.formFiller.track(hit)
    }

    func end(_ hit: PageHit, editor: DocumentEditor) {
        editor.formFiller.release(editor: editor)
    }

    func command(_ key: KeyCommand, editor: DocumentEditor) -> Bool {
        let filler = editor.formFiller
        switch key {
        case .tab: filler.move(1, from: filler.focused, editor: editor)
        case .backtab: filler.move(-1, from: filler.focused, editor: editor)
        case .cancel where filler.focused != nil: filler.end(editor: editor)
        default: return leave(key, editor: editor)
        }
        return true
    }

    func deactivate(editor: DocumentEditor) {
        editor.formFiller.end(editor: editor)
    }
}
