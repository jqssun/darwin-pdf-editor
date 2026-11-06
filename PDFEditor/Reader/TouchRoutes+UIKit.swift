#if os(iOS)
import CoreGraphics

enum TapRoute {
    case common
    case commonFirst(() -> Void)
    case tool(() -> Void)
    case wait(() -> Void)
    case shortTap(() -> Void)
    case ignore
}

enum Deferral {
    case tapWait
    case shortTap
}

@MainActor
protocol ActionTool: PageTool {}

@MainActor
protocol WaitingTool: PageTool {}

@MainActor
protocol InkTool: ActionTool {}

extension PageTool {
    func grabs(_ hit: PageHit, editor: DocumentEditor) -> Bool {
        true
    }

    func route(_ touch: TouchHit, editor: DocumentEditor) -> TapRoute {
        _route(touch, editor: editor)
    }

    fileprivate func _route(_ touch: TouchHit, editor: DocumentEditor) -> TapRoute {
        if touch.double { return .common }
        return touch.acts ? .tool(_click(touch.hit, editor: editor)) : .ignore
    }

    fileprivate func _click(_ hit: PageHit, editor: DocumentEditor) -> () -> Void {
        {
            self.begin(hit, editor: editor)
            self.end(hit, editor: editor)
        }
    }
}

extension DocumentEditor {
    var pointing: Bool {
        tool === pointer || tool is PointerBacked
    }
}

@MainActor
struct TouchRouter {
    let editor: DocumentEditor
    let menu: TouchMenu
    let shown: Bool
    let later: @MainActor (Deferral, @escaping () -> Void) -> Void

    func tap(_ touch: TouchHit) {
        let moving = TouchAnnotation.moves(editor.pointer.selection)
        let route = editor.pointing || moving ? .common : editor.tool.route(touch, editor: editor)
        switch route {
        case .common:
            _common(touch, actions: editor.pointing)
        case let .commonFirst(action):
            if !_common(touch, actions: false) { action() }
        case let .tool(action):
            editor.pointer.deselect(editor: editor)
            action()
        case let .wait(action):
            later(.tapWait) { [editor] in
                editor.pointer.deselect(editor: editor)
                action()
            }
        case let .shortTap(action):
            if !_common(touch, actions: false), !shown { later(.shortTap, action) }
        case .ignore:
            break
        }
    }

    @discardableResult
    private func _common(_ touch: TouchHit, actions: Bool) -> Bool {
        if touch.double { return _double(touch) }
        let hit = touch.hit
        if let handled = _front(hit) { return handled }
        let pointer = editor.pointer
        let found = touch.target
        if hit.event.clickCount > 1, found?.subtype != "Widget" { return false }
        let forms = _forms(found, at: hit, actions: actions)
        if forms > 1 { return true }
        guard let found else {
            if actions { pointer.tap(hit, target: nil, editor: editor) }
            guard !pointer.selection.isEmpty else { return forms > 0 }
            pointer.deselect(editor: editor)
            return true
        }
        if actions, found.subtype == "Link" { pointer.tap(hit, target: found, editor: editor) }
        if !pointer.selection.contains(found) { pointer.deselect(editor: editor) }
        switch found.subtype {
        case "Link":
            return actions
        case "Text", "Caret":
            pointer.note(found, editor: editor)
        default:
            pointer.select(found, on: hit.index, editor: editor)
            menu.annotations(at: hit.event.location)
        }
        return true
    }

    private func _front(_ hit: PageHit) -> Bool? {
        let pointer = editor.pointer
        let text = editor.selectTool
        if text.selection != nil {
            if text.contains(hit) { menu.text() } else { text.deactivate(editor: editor) }
            return true
        }
        guard TouchAnnotation.moves(pointer.selection) else { return nil }
        guard hit.event.clickCount == 1 else { return false }
        guard pointer.holds(hit), let selected = pointer.selected else {
            pointer.deselect(editor: editor)
            return true
        }
        switch selected.subtype {
        case "FreeText": _edit(selected, at: hit)
        case "Text": pointer.note(selected, editor: editor)
        default: menu.annotations(at: hit.event.location)
        }
        return true
    }

    private func _forms(_ found: Annot?, at hit: PageHit, actions: Bool) -> Int {
        let filler = editor.formFiller
        guard let found, found.subtype == "Widget" else {
            guard filler.focused != nil else { return 0 }
            filler.end(editor: editor)
            return 1
        }
        if actions {
            editor.pointer.tap(hit, target: found, editor: editor)
        } else {
            filler.activate(found, editor: editor, actions: false)
        }
        return 2
    }

    private func _double(_ touch: TouchHit) -> Bool {
        let pointer = editor.pointer
        let moving = TouchAnnotation.moves(pointer.selection)
        if moving, !pointer.holds(touch.hit) { return false }
        guard let free = moving ? pointer.selected : touch.target, free.subtype == "FreeText" else { return moving }
        _edit(free, at: touch.hit)
        return true
    }

    private func _edit(_ free: Annot, at hit: PageHit) {
        let inside = PageHit(page: hit.page, index: hit.index, point: hit.point.clamped(in: free.rect), zoom: hit.zoom, event: hit.event)
        editor.pointer.edit(at: inside, editor: editor)
    }
}

@MainActor
protocol ShapingTool: ActionTool {}

extension ShapingTool {
    func route(_ touch: TouchHit, editor: DocumentEditor) -> TapRoute {
        touch.double || !touch.acts ? .common : .commonFirst(_click(touch.hit, editor: editor))
    }
}

extension PenTool: InkTool {}

extension EraserTool: InkTool {}

extension ShapeTool: ShapingTool {}

extension DistanceTool: ShapingTool {}

extension RedactTool: ActionTool {}

extension MarqueeTool: ActionTool {}

extension ContentImageTool: ActionTool {}

extension MarkupTool: ActionTool {
    func route(_ touch: TouchHit, editor: DocumentEditor) -> TapRoute {
        let hit = touch.hit
        guard touch.acts, hit.event.clickCount == 1, TouchAnnotation.annotation(at: hit, of: kind.markup.map { [$0] } ?? []) == nil,
              let word = editor.selectTool.word(at: hit, editor: editor) else { return .common }
        return .tool { [self] in Markup.apply(kind, params: settings[kind], to: word, editor: editor, author: settings.author) }
    }
}

extension VertexTool: ActionTool {
    func route(_ touch: TouchHit, editor: DocumentEditor) -> TapRoute {
        if touch.double { return .ignore }
        guard touch.acts else { return .common }
        let click = _click(touch.hit, editor: editor)
        guard page == nil, touch.hit.event.clickCount == 1, let found = touch.target else { return .tool(click) }
        let same = switch self {
        case let tool as PolygonTool: found.subtype == (tool.shape == .polyline ? "PolyLine" : "Polygon") && MeasureKind(found) == nil
        case let tool as PolyTool: MeasureKind(found) == tool.kind
        default: false
        }
        return same ? .common : .tool(click)
    }
}

extension ContentTextTool: ActionTool {
    func route(_ touch: TouchHit, editor: DocumentEditor) -> TapRoute {
        touch.double && isEditing ? .ignore : _route(touch, editor: editor)
    }
}

extension TextBoxTool: WaitingTool {
    func route(_ touch: TouchHit, editor: DocumentEditor) -> TapRoute {
        touch.double || touch.target?.subtype == "FreeText" ? .common : .tool(_click(touch.hit, editor: editor))
    }
}

extension NoteTool: WaitingTool {}

extension StampTool {
    func route(_ touch: TouchHit, editor: DocumentEditor) -> TapRoute {
        touch.double ? .common : .shortTap(_click(touch.hit, editor: editor))
    }

    func grabs(_ hit: PageHit, editor: DocumentEditor) -> Bool {
        false
    }
}

extension CropTool: ActionTool {
    func grabs(_ hit: PageHit, editor: DocumentEditor) -> Bool {
        crop.grabs(hit)
    }
}

extension LinkTool: ActionTool {
    func grabs(_ hit: PageHit, editor: DocumentEditor) -> Bool {
        !picking
    }
}

extension CalibrateTool: ActionTool {
    func grabs(_ hit: PageHit, editor: DocumentEditor) -> Bool {
        step != .manual
    }
}

extension InlineTool {
    func grabs(_ hit: PageHit, editor: DocumentEditor) -> Bool {
        false
    }
}

extension SignatureTool: WaitingTool {
    func grabs(_ hit: PageHit, editor: DocumentEditor) -> Bool {
        false
    }
}

extension MarkTool: WaitingTool {
    func route(_ touch: TouchHit, editor: DocumentEditor) -> TapRoute {
        touch.double ? .common : .wait(_click(touch.hit, editor: editor))
    }

    func grabs(_ hit: PageHit, editor: DocumentEditor) -> Bool {
        false
    }
}

extension ImageTool: WaitingTool {
    func grabs(_ hit: PageHit, editor: DocumentEditor) -> Bool {
        false
    }
}
#endif
