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

@MainActor
enum Sheet {
    static func present(_ content: (@escaping () -> Void) -> some View) {
        var sheet: SheetHandle?
        sheet = show(content { sheet?.close() })
    }
}

@MainActor
enum Popover {}

@MainActor
enum ImagePicker {
    static func image(message: String? = nil, prompt: String? = nil) async -> PlatformImage? {
        await urls(message: message, prompt: prompt).first.flatMap(PlatformImage.init(contentsOf:))
    }
}

enum AlertStyle {
    case warning
    case informational
    case critical
}

@MainActor
enum Alert {}

@MainActor
enum Confirm {
    static func ask(_ message: String, info: String = "", action: String, suppression: String? = nil) async -> Bool {
        if let suppression, UserDefaults.standard.bool(forKey: suppression) { return true }
        let answer = await Alert.show(message, info: info, buttons: [action, String(localized: "Cancel")], suppressible: suppression != nil)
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
