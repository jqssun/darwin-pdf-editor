#if os(iOS)
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

extension UIView {
    var presenter: Presenter? {
        window?.rootViewController
    }
}

extension UIViewController {
    var top: UIViewController {
        var top = self
        while let next = top.presentedViewController, !next.isBeingDismissed {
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

    func sheeted(_ delegate: UISheetPresentationControllerDelegate) -> Self {
        modalPresentationStyle = .pageSheet
        if let sheet = sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.prefersGrabberVisible = true
            sheet.delegate = delegate
        }
        return self
    }
}

extension UIPopoverPresentationController {
    func anchor(_ view: UIView, _ rect: CGRect?) {
        sourceView = view
        sourceRect = rect ?? CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 0, height: 0)
        if rect == nil { permittedArrowDirections = [] }
    }
}

extension Sheet {
    static func show(_ content: some View, on presenter: Presenter?) -> SheetHandle {
        let host = SizingHost(rootView: content, sizing: .preferredContentSize)
        host.modalPresentationStyle = .formSheet
        host.isModalInPresentation = true
        let sheet = SheetHandle { [weak host] done in
            guard let host else { return done() }
            host.dismissAfterTransition(done)
        }
        presenter?.top.presentAfterTransition(host) { !sheet.isClosed }
        return sheet
    }
}

extension Popover {
    static func show(from view: UIView, rect: CGRect?, _ content: (@escaping () -> Void) -> some View) {
        guard let top = view.presenter?.top else { return }
        weak var shown: UIViewController?
        let host = SizingHost(rootView: content { shown?.presentingViewController?.dismiss(animated: true) }, sizing: .preferredContentSize)
        shown = host
        host.modalPresentationStyle = .popover
        host.popoverPresentationController?.anchor(view, rect)
        host.popoverPresentationController?.adaptiveSheetPresentationController.detents = [.medium(), .large()]
        top.presentAfterTransition(host)
    }
}

struct _AnchorView: UIViewRepresentable {
    let anchor: PopoverAnchor

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        anchor.view = view
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        anchor.view = view
    }
}

extension FilePicker {
    static func urls(
        _ types: [UTType],
        message: String? = nil,
        prompt: String? = nil,
        multiple: Bool = false,
        on presenter: Presenter?
    ) async -> [URL] {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        picker.allowsMultipleSelection = multiple
        return await DocumentPicker.present(picker, on: presenter)
    }
}

extension ImagePicker {
    static func urls(
        message: String? = nil,
        prompt: String? = nil,
        multiple: Bool = false,
        on presenter: Presenter?,
        from view: UIView? = nil,
        rect: CGRect? = nil
    ) async -> [URL] {
        guard let presenter else { return [] }
        let sources = [String(localized: "Photo Library"), String(localized: "Files")]
        guard let source = await _choose(message, sources, on: presenter.top, from: view, rect: rect) else { return [] }
        guard source == 0 else { return await FilePicker.urls([.image], multiple: multiple, on: presenter) }
        return await _Photos.present(multiple: multiple, on: presenter)
    }

    private static func _choose(
        _ message: String?,
        _ titles: [String],
        on top: UIViewController,
        from view: UIView?,
        rect: CGRect?
    ) async -> Int? {
        await withCheckedContinuation { continuation in
            let sheet = UIAlertController(title: message, message: nil, preferredStyle: .actionSheet)
            for (index, title) in titles.enumerated() {
                sheet.addAction(UIAlertAction(title: title, style: .default) { _ in continuation.resume(returning: index) })
            }
            sheet.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel) { _ in continuation.resume(returning: nil) })
            sheet.popoverPresentationController?.anchor(view ?? top.view, rect)
            top.presentAfterTransition(sheet)
        }
    }
}

@MainActor
class PickerDelegate: NSObject, UIAdaptivePresentationControllerDelegate {
    private var done: CheckedContinuation<[URL], Never>?

    func _present(_ picker: UIViewController, on presenter: Presenter?) async -> [URL] {
        guard let top = presenter?.top else { return [] }
        picker.presentationController?.delegate = self
        return await withCheckedContinuation { done in
            self.done = done
            top.presentAfterTransition(picker)
        }
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        _finish([])
    }

    func _finish(_ urls: [URL]) {
        done?.resume(returning: urls)
        done = nil
    }
}

final class DocumentPicker: PickerDelegate, UIDocumentPickerDelegate {
    static func present(_ picker: UIDocumentPickerViewController, on presenter: Presenter?) async -> [URL] {
        let delegate = DocumentPicker()
        picker.delegate = delegate
        return await delegate._present(picker, on: presenter)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        _finish(urls)
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        _finish([])
    }
}

private final class _Photos: PickerDelegate, PHPickerViewControllerDelegate {
    static func present(multiple: Bool, on presenter: Presenter) async -> [URL] {
        var config = PHPickerConfiguration()
        config.filter = .images
        config.selectionLimit = multiple ? 0 : 1
        let picker = PHPickerViewController(configuration: config)
        let delegate = _Photos()
        picker.delegate = delegate
        return await delegate._present(picker, on: presenter)
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        let folder = Self._folder()
        let loads = results.map { result in Task { await Self._load(result.itemProvider, into: folder) } }
        Task {
            var urls: [URL] = []
            for load in loads {
                if let url = await load.value { urls.append(url) }
            }
            _finish(urls)
        }
    }

    private static func _folder() -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Photos", isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private static func _load(_ provider: NSItemProvider, into folder: URL) async -> URL? {
        await withCheckedContinuation { continuation in
            provider.loadFileRepresentation(forTypeIdentifier: UTType.image.identifier) { url, _ in
                continuation.resume(returning: url.flatMap { _copy($0, into: folder) })
            }
        }
    }

    private nonisolated static func _copy(_ url: URL, into folder: URL) -> URL? {
        let target = folder.appendingPathComponent(UUID().uuidString).appendingPathExtension(url.pathExtension)
        return (try? FileManager.default.copyItem(at: url, to: target)) != nil ? target : nil
    }
}

extension AlertPanel {
    static func show(
        _ message: String,
        info: String = "",
        buttons: [String] = [],
        style: AlertStyle = .warning,
        suppressible: Bool = false,
        on presenter: Presenter?
    ) async -> (index: Int, suppressed: Bool) {
        guard let top = presenter?.top else { return (-1, false) }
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
    static func ask(_ name: String, on presenter: Presenter?) async -> String? {
        await UIAlertController.prompt(_title(name), message: _info, on: presenter) {
            $0.isSecureTextEntry = true
            $0.textContentType = .password
        }
    }
}

extension UIAlertController {
    static func prompt(
        _ title: String,
        message: String,
        on presenter: Presenter?,
        field: @escaping (UITextField) -> Void
    ) async -> String? {
        guard let host = presenter?.top else { return nil }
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
