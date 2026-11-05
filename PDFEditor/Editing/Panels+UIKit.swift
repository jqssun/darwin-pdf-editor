#if os(iOS)
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

extension UIApplication {
    var activeScene: UIWindowScene? {
        let window = UIResponder.focused.flatMap { sequence(first: $0, next: \.next).lazy.compactMap { $0 as? UIWindow }.first }
        if let scene = window?.windowScene { return scene }
        let scenes = connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
    }
}

extension UIViewController {
    static var top: UIViewController? {
        let scene = UIApplication.shared.activeScene
        var top = (scene?.keyWindow ?? scene?.windows.first)?.rootViewController
        while let next = top?.presentedViewController, !next.isBeingDismissed {
            top = next
        }
        return top
    }

    func presentAfterTransition(_ controller: UIViewController, if allowed: @escaping @MainActor () -> Bool = { true }) {
        guard let coordinator = transitionCoordinator else {
            if allowed() { present(controller, animated: true) }
            return
        }
        coordinator.animate(alongsideTransition: nil) { [weak self] _ in self?.presentAfterTransition(controller, if: allowed) }
    }

    func dismissAfterTransition(_ done: @escaping SheetHandle.Done) {
        guard let presenter = presentingViewController else { return done() }
        guard isBeingPresented, let coordinator = transitionCoordinator else { return presenter.dismiss(animated: true, completion: done) }
        coordinator.animate(alongsideTransition: nil) { _ in presenter.dismiss(animated: true, completion: done) }
    }

    func anchor(_ presented: UIViewController) {
        guard let popover = presented.popoverPresentationController else { return }
        let base: UIView = view.window ?? view
        popover.sourceView = base
        if let spot = (view.window as? TouchWindow)?.spot {
            popover.sourceRect = CGRect(origin: spot, size: .zero).insetBy(dx: -1, dy: -1)
        } else {
            popover.sourceRect = CGRect(x: base.bounds.midX, y: base.bounds.midY, width: 0, height: 0)
            popover.permittedArrowDirections = []
        }
    }
}

final class TouchWindow: UIWindow {
    private(set) var spot: CGPoint?

    override func sendEvent(_ event: UIEvent) {
        if let touch = event.allTouches?.first(where: { $0.phase == .began }) { spot = touch.location(in: self) }
        super.sendEvent(event)
    }
}

private final class _Host<Content: View>: UIHostingController<Content> {
    override init(rootView: Content) {
        super.init(rootView: rootView)
        if #available(iOS 16, *) { sizingOptions = .preferredContentSize } else { _fit() }
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if #unavailable(iOS 16) { _fit() }
    }

    private func _fit() {
        let size = view.intrinsicContentSize
        if preferredContentSize != size { preferredContentSize = size }
    }
}

extension Sheet {
    static func show(_ content: some View) -> SheetHandle {
        let host = _Host(rootView: content)
        host.modalPresentationStyle = .formSheet
        host.isModalInPresentation = true
        let sheet = SheetHandle { [weak host] done in
            guard let host else { return done() }
            host.dismissAfterTransition(done)
        }
        UIViewController.top?.presentAfterTransition(host) { !sheet.isClosed }
        return sheet
    }
}

extension Popover {
    static func show(_ content: (@escaping () -> Void) -> some View) {
        guard let top = UIViewController.top else { return }
        weak var shown: UIViewController?
        let host = _Host(rootView: content { shown?.presentingViewController?.dismiss(animated: true) })
        shown = host
        host.modalPresentationStyle = .popover
        top.anchor(host)
        host.popoverPresentationController?.adaptiveSheetPresentationController.detents = [.medium(), .large()]
        top.presentAfterTransition(host)
    }
}

extension ImagePicker {
    static func urls(message: String? = nil, prompt: String? = nil, multiple: Bool = false) async -> [URL] {
        guard let top = UIViewController.top else { return [] }
        let sources = [String(localized: "Photo Library"), String(localized: "Files")]
        guard let source = await _choose(message, sources, from: top) else { return [] }
        guard source == 0 else {
            let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.image], asCopy: true)
            picker.allowsMultipleSelection = multiple
            return await DocumentPicker.present(picker)
        }
        return await withCheckedContinuation { continuation in
            top.presentAfterTransition(_Photos(multiple) { continuation.resume(returning: $0) }.picker)
        }
    }

    private static func _choose(_ message: String?, _ titles: [String], from top: UIViewController) async -> Int? {
        await withCheckedContinuation { continuation in
            let sheet = UIAlertController(title: message, message: nil, preferredStyle: .actionSheet)
            for (index, title) in titles.enumerated() {
                sheet.addAction(UIAlertAction(title: title, style: .default) { _ in continuation.resume(returning: index) })
            }
            sheet.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel) { _ in continuation.resume(returning: nil) })
            top.anchor(sheet)
            top.presentAfterTransition(sheet)
        }
    }
}

@MainActor
final class DocumentPicker: NSObject, UIDocumentPickerDelegate, UIAdaptivePresentationControllerDelegate {
    private var done: CheckedContinuation<[URL], Never>?

    static func present(_ picker: UIDocumentPickerViewController) async -> [URL] {
        guard let top = UIViewController.top else { return [] }
        let delegate = DocumentPicker()
        picker.delegate = delegate
        picker.presentationController?.delegate = delegate
        let urls = await withCheckedContinuation { done in
            delegate.done = done
            top.presentAfterTransition(picker)
        }
        withExtendedLifetime(delegate) {}
        return urls
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        _finish(urls)
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        _finish([])
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        _finish([])
    }

    private func _finish(_ urls: [URL]) {
        done?.resume(returning: urls)
        done = nil
    }
}

@MainActor
private final class _Photos: NSObject, PHPickerViewControllerDelegate, UIAdaptivePresentationControllerDelegate {
    let picker: PHPickerViewController
    private var done: (([URL]) -> Void)?
    private var keep: _Photos?

    init(_ multiple: Bool, done: @escaping ([URL]) -> Void) {
        var config = PHPickerConfiguration()
        config.filter = .images
        config.selectionLimit = multiple ? 0 : 1
        picker = PHPickerViewController(configuration: config)
        self.done = done
        super.init()
        keep = self
        picker.delegate = self
        picker.presentationController?.delegate = self
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        let providers = results.map(\.itemProvider)
        Task {
            var urls: [URL] = []
            for provider in providers {
                if let url = await Self._load(provider) { urls.append(url) }
            }
            _finish(urls)
        }
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        _finish([])
    }

    private func _finish(_ urls: [URL]) {
        done?(urls)
        done = nil
        keep = nil
    }

    private static func _load(_ provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            provider.loadFileRepresentation(forTypeIdentifier: UTType.image.identifier) { url, _ in
                continuation.resume(returning: url.flatMap(_copy))
            }
        }
    }

    private nonisolated static func _copy(_ url: URL) -> URL? {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let target = folder.appendingPathComponent(url.lastPathComponent)
        guard (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil,
              (try? FileManager.default.copyItem(at: url, to: target)) != nil else { return nil }
        return target
    }
}

extension Alert {
    static func show(
        _ message: String,
        info: String = "",
        buttons: [String] = [],
        style: AlertStyle = .warning,
        suppressible: Bool = false
    ) async -> (index: Int, suppressed: Bool) {
        guard let top = UIViewController.top else { return (-1, false) }
        let titles = buttons.isEmpty ? [String(localized: "OK")] : buttons
        let cancel = titles.firstIndex(of: String(localized: "Cancel"))
        return await withCheckedContinuation { continuation in
            let alert = UIAlertController(title: message, message: info.isEmpty ? nil : info, preferredStyle: .alert)
            for (index, title) in titles.enumerated() {
                let action = UIAlertAction(title: title, style: index == cancel ? .cancel : .default) { _ in
                    continuation.resume(returning: (index, false))
                }
                alert.addAction(action)
                guard index == 0 else { continue }
                alert.preferredAction = action
                if suppressible {
                    alert.addAction(UIAlertAction(title: String(localized: "Don’t Show Again"), style: .default) { _ in
                        continuation.resume(returning: (0, true))
                    })
                }
            }
            top.presentAfterTransition(alert)
        }
    }
}

extension PasswordPrompt {
    static func ask(_ name: String, sheet: Bool = true) async -> String? {
        await UIAlertController.prompt(_title(name), message: _info) {
            $0.isSecureTextEntry = true
            $0.textContentType = .password
        }
    }
}

extension UIAlertController {
    static func prompt(
        _ title: String,
        message: String,
        field: @escaping (UITextField) -> Void
    ) async -> String? {
        guard let host = UIViewController.top else { return nil }
        return await withCheckedContinuation { continuation in
            let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
            alert.addTextField(configurationHandler: field)
            alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel) { _ in continuation.resume(returning: nil) })
            let ok = UIAlertAction(title: String(localized: "OK"), style: .default) { [weak alert] _ in
                continuation.resume(returning: alert?.textFields?.first?.text ?? "")
            }
            alert.addAction(ok)
            alert.preferredAction = ok
            host.presentAfterTransition(alert)
        }
    }
}
#endif
