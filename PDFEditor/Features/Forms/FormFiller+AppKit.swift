#if os(macOS)
import AppKit

extension FormFiller {
    static func _comboFrame(_ widget: CGRect, font: NSFont) -> CGRect {
        let probe = NSComboBox(frame: NSRect(x: 0, y: 0, width: 100, height: 22))
        probe.font = font
        probe.controlSize = .regular
        guard let cell = probe.cell as? NSComboBoxCell else { return widget.insetBy(dx: -8, dy: -3) }
        let title = cell.titleRect(forBounds: probe.bounds)
        let below = probe.isFlipped ? probe.bounds.height - title.maxY : title.minY
        return CGRect(
            x: widget.minX - title.minX,
            y: widget.minY - below,
            width: widget.width + 100 - title.width,
            height: widget.height + 22 - title.height
        )
    }

    func _showCheck(_ lines: [String], from view: NSView, rect: CGRect) async {
        let menu = NSMenu()
        lines.forEach { menu.addItem(withTitle: $0, action: nil, keyEquivalent: "") }
        let spot = NSPoint(x: rect.minX, y: view.isFlipped ? rect.maxY : rect.minY)
        _ = await Modal.run { menu.popUp(positioning: nil, at: spot, in: view) }
    }

    func _attach(_ inline: InlineEditor, editor: DocumentEditor) {}

    func _attach(_ view: NSView, editor: DocumentEditor) {}
}
#endif
