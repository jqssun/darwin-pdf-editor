#if os(macOS)
import AppKit

final class PageNumberPanel: NSPanel {
    private let field = NSTextField()

    init(text: String, numeric: Bool) {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 152, height: 92),
            styleMask: [.titled, .utilityWindow, .docModalWindow],
            backing: .buffered,
            defer: true
        )
        title = String(localized: "Page Number")
        let small = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        field.font = small
        field.controlSize = .small
        if numeric {
            let format = NumberFormatter()
            format.numberStyle = .decimal
            format.minimum = 1
            format.maximumFractionDigits = 0
            format.isPartialStringValidationEnabled = true
            field.formatter = format
        }
        field.stringValue = text
        let label = NSTextField(labelWithString: String(localized: "Go to page:"))
        label.font = small
        label.alignment = .right
        let cancel = NSButton(title: String(localized: "Cancel"), target: self, action: #selector(_cancel))
        cancel.keyEquivalent = "\u{1b}"
        let ok = NSButton(title: String(localized: "OK"), target: self, action: #selector(_confirm))
        ok.keyEquivalent = "\r"
        let view = NSView()
        for item in [label, field, cancel, ok] {
            item.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(item)
        }
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            label.firstBaselineAnchor.constraint(equalTo: field.firstBaselineAnchor),
            field.leadingAnchor.constraint(equalTo: label.trailingAnchor, constant: 8),
            field.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            field.topAnchor.constraint(equalTo: view.topAnchor, constant: 20),
            field.widthAnchor.constraint(greaterThanOrEqualToConstant: 60),
            cancel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            cancel.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -20),
            cancel.widthAnchor.constraint(equalTo: ok.widthAnchor),
            ok.leadingAnchor.constraint(equalTo: cancel.trailingAnchor, constant: 12),
            ok.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            ok.lastBaselineAnchor.constraint(equalTo: cancel.lastBaselineAnchor)
        ])
        contentView = view
        initialFirstResponder = field
    }

    func begin(for window: NSWindow, done: @escaping (String) -> Void) {
        window.beginSheet(self) { response in
            if response == .OK { done(self.field.stringValue) }
        }
    }

    @objc private func _cancel(_ sender: Any?) {
        sheetParent?.endSheet(self, returnCode: .cancel)
    }

    @objc private func _confirm(_ sender: Any?) {
        guard makeFirstResponder(nil) else { return }
        sheetParent?.endSheet(self, returnCode: .OK)
    }
}
#else
import UIKit

@MainActor
enum PageNumberPanel {
    static func ask(_ text: String, numeric: Bool) async -> String? {
        await UIAlertController.prompt(String(localized: "Page Number"), message: String(localized: "Go to page:")) {
            $0.text = text
            $0.keyboardType = numeric ? .numberPad : .default
        }
    }
}
#endif
