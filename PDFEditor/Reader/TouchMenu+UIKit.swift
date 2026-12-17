#if os(iOS)
import UIKit

@MainActor
final class TouchMenu: NSObject {
    private weak var view: DocumentView?
    private let selection: TouchSelection
    private var interaction: UIInteraction?
    private var shown: (nodes: () -> [MenuNode], text: Bool, target: () -> CGRect?)?
    private var presented = false

    init(selection: TouchSelection) {
        self.selection = selection
    }

    func attach(_ view: DocumentView) {
        self.view = view
        if #available(iOS 16, *) {
            let menu = UIEditMenuInteraction(delegate: self)
            view.addInteraction(menu)
            interaction = menu
        }
    }

    func text() {
        guard selection.touching, let editor = view?.editor, let text = editor.selectTool.selection else { return }
        _present({ ContextMenu.text(text, editor: editor) }, text: true) { [selection] in selection.menuRect() }
    }

    func annotations(at point: CGPoint) {
        guard let view, let editor = view.editor, !editor.pointer.selection.isEmpty else { return }
        let annots = editor.pointer.selection
        let index = editor.pointer.selectedIndex
        _present({ ContextMenu.annotations(annots, editor: editor) }, text: false) { [weak view] in
            guard let view else { return nil }
            guard TouchAnnotation.moves(annots) else { return CGRect(origin: point, size: .zero) }
            let pad = editor.pointer.chrome.outset
            return annots.compactMap { view.viewRect($0.rect, page: index)?.insetBy(dx: -pad, dy: -pad) }.reduce(CGRect.null) { $0.union($1) }
        }
    }

    func page(_ hit: PageHit, at point: CGPoint) {
        guard let editor = view?.editor else { return }
        let nodes = ContextMenu.page(hit, editor: editor)
        guard !nodes.isEmpty else { return }
        _present({ nodes }, text: false) { CGRect(origin: point, size: .zero) }
    }

    var isShown: Bool {
        if #available(iOS 16, *) { return presented }
        return UIMenuController.shared.isMenuVisible
    }

    func hide() {
        guard let view else { return }
        if #available(iOS 16, *), let menu = interaction as? UIEditMenuInteraction {
            menu.dismissMenu()
        } else {
            UIMenuController.shared.hideMenu(from: view)
        }
    }

    private func _present(_ nodes: @escaping () -> [MenuNode], text: Bool, target: @escaping () -> CGRect?) {
        guard let view, let rect = target() else { return }
        shown = (nodes, text, target)
        view.becomeFirstResponder()
        if #available(iOS 16, *), let menu = interaction as? UIEditMenuInteraction {
            menu.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil, sourcePoint: CGPoint(x: rect.midX, y: rect.minY)))
        } else {
            EditMenuItems.show(nodes(), in: view, rect: rect)
        }
    }
}

@available(iOS 16, *)
extension TouchMenu: @MainActor UIEditMenuInteractionDelegate {
    func editMenuInteraction(
        _ interaction: UIEditMenuInteraction,
        menuFor configuration: UIEditMenuConfiguration,
        suggestedActions: [UIMenuElement]
    ) -> UIMenu? {
        guard let shown, let view, let editor = view.editor else { return nil }
        guard shown.text, let text = editor.selectTool.selection else { return UIMenu(nodes: shown.nodes(), from: view) }
        return UIMenu(children: suggestedActions + [UIMenu(nodes: ContextMenu.marks(text, editor: editor), from: view)])
    }

    func editMenuInteraction(_ interaction: UIEditMenuInteraction, targetRectFor configuration: UIEditMenuConfiguration) -> CGRect {
        shown?.target() ?? .null
    }

    func editMenuInteraction(
        _ interaction: UIEditMenuInteraction,
        willPresentMenuFor configuration: UIEditMenuConfiguration,
        animator: UIEditMenuInteractionAnimating
    ) {
        presented = true
    }

    func editMenuInteraction(
        _ interaction: UIEditMenuInteraction,
        willDismissMenuFor configuration: UIEditMenuConfiguration,
        animator: UIEditMenuInteractionAnimating
    ) {
        presented = false
    }
}
#endif
