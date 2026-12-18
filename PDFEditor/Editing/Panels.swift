import SwiftUI

@MainActor
final class SheetHandle {
    typealias Done = @MainActor () -> Void

    private var dismiss: ((@escaping Done) -> Void)?

    var isClosed: Bool {
        dismiss == nil
    }

    init(_ dismiss: @escaping (@escaping Done) -> Void) {
        self.dismiss = dismiss
    }

    func close() {
        _close {}
    }

    func close() async {
        await withCheckedContinuation { done in _close { done.resume() } }
    }

    private func _close(_ done: @escaping Done) {
        guard let dismiss else { return done() }
        self.dismiss = nil
        dismiss(done)
    }
}

extension DocumentEditor {
    var presenter: Presenter? {
        model?.presenter
    }
}

@MainActor
enum Sheet {
    static func present(on presenter: Presenter?, _ content: (@escaping () -> Void) -> some View) {
        var sheet: SheetHandle?
        sheet = show(content { sheet?.close() }, on: presenter)
    }
}

@MainActor
enum Popover {}

@MainActor
final class PopoverAnchor {
    weak var view: PlatformView?
}

extension View {
    func popoverAnchor(_ anchor: PopoverAnchor) -> some View {
        background(_AnchorView(anchor: anchor))
    }

    func picked(_ on: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8)
        return padding(4)
            .background(on ? Color.accentColor.opacity(0.12) : .clear, in: shape)
            .overlay(shape.strokeBorder(on ? Color.accentColor : .clear, lineWidth: 2))
            .contentShape(shape)
            .accessibilityAddTraits(on ? .isSelected : [])
    }

    func rowButton() -> some View {
        #if os(iOS)
        buttonStyle(.borderless)
        #else
        self
        #endif
    }
}

@MainActor
enum FilePicker {}

@MainActor
enum ImagePicker {
    static func image(
        message: String? = nil,
        prompt: String? = nil,
        on presenter: Presenter?,
        from view: PlatformView? = nil,
        rect: CGRect? = nil
    ) async -> PlatformImage? {
        await urls(message: message, prompt: prompt, on: presenter, from: view, rect: rect).first.flatMap(PlatformImage.init(contentsOf:))
    }

    static func image(message: String, prompt: String? = nil, editor: DocumentEditor, at rect: CGRect, page: Int) async -> PlatformImage? {
        let view = editor.host as? DocumentView
        return await image(message: message, prompt: prompt, on: editor.presenter, from: view, rect: view?.viewRect(rect, page: page))
    }
}

enum AlertStyle {
    case warning
    case informational
    case critical
}

@MainActor
enum AlertPanel {}

@MainActor
enum Confirm {
    static func ask(
        _ message: String,
        info: String = "",
        action: String,
        suppression: String? = nil,
        on presenter: Presenter?
    ) async -> Bool {
        if let suppression, UserDefaults.standard.bool(forKey: suppression) { return true }
        let answer = await AlertPanel.show(
            message,
            info: info,
            buttons: [action, String(localized: "Cancel")],
            suppressible: suppression != nil,
            on: presenter
        )
        if answer.index == 0, answer.suppressed, let suppression { UserDefaults.standard.set(true, forKey: suppression) }
        return answer.index == 0
    }
}

@MainActor
enum PasswordPrompt {
    static func _title(_ name: String) -> String {
        String(localized: "“\(name)” is password protected.")
    }

    static var _info: String {
        String(localized: "Enter password to unlock it.")
    }
}
