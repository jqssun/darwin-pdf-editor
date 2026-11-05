#if os(iOS)
import SwiftUI
import UIKit
import UniformTypeIdentifiers

@main
final class PDFEditorApp: UIResponder, UIApplicationDelegate {
    override func buildMenu(with builder: any UIMenuBuilder) {
        super.buildMenu(with: builder)
        MainMenu.build(builder)
    }

    @objc func showSettings(_ sender: Any?) {
        guard let top = UIViewController.top else { return }
        let host = UIHostingController(rootView: SettingsView())
        host.title = String(localized: "\(Self.name) Settings")
        host.navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak host] _ in
            host?.dismiss(animated: true)
        })
        let navigation = UINavigationController(rootViewController: host)
        navigation.modalPresentationStyle = .formSheet
        top.presentAfterTransition(navigation)
    }

    @objc func newDocument(_ sender: Any?) {
        PDFFileDocument.open(untitled: PDFFileDocument.blank)
    }

    @objc func openDocument(_ sender: Any?) {
        DocumentBrowser.pick()
    }
}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    let browser = DocumentBrowser()

    static var active: SceneDelegate? {
        UIApplication.shared.activeScene?.delegate as? SceneDelegate
    }

    static var all: [SceneDelegate] {
        UIApplication.shared.connectedScenes.compactMap { $0.delegate as? SceneDelegate }
    }

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = TouchWindow(windowScene: scene)
        window.rootViewController = browser
        window.makeKeyAndVisible()
        self.window = window
        if !options.urlContexts.isEmpty {
            self.scene(scene, openURLContexts: options.urlContexts)
        } else if let url = (options.userActivities.first ?? session.stateRestorationActivity).flatMap(DocumentBrowser._url) {
            browser.present(url)
        }
    }

    func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) {
        for context in contexts {
            browser.revealDocument(at: context.url, importIfNeeded: true) { [weak self] url, error in
                guard let url else { return DocumentBrowser.fail(error) }
                DocumentBrowser.open(url, from: self?.browser)
            }
        }
    }

    func sceneDidEnterBackground(_ scene: UIScene) {
        browser.reader?.document.autosave(completionHandler: nil)
    }

    func sceneDidDisconnect(_ scene: UIScene) {
        browser.reader?.close()
    }

    func stateRestorationActivity(for scene: UIScene) -> NSUserActivity? {
        browser.reader.flatMap { DocumentBrowser._activity($0.document.fileURL) }
    }
}

final class DocumentBrowser: UIDocumentBrowserViewController, @preconcurrency UIDocumentBrowserViewControllerDelegate {
    static let activityType = "\(Bundle.main.bundleIdentifier ?? "PDFEditor").document"
    private static let bookmarkKey = "bookmark"

    weak var reader: ReaderController?
    private var opening = false

    init() {
        super.init(forOpening: [.pdf])
        delegate = self
        allowsDocumentCreation = true
        allowsPickingMultipleItems = UIApplication.shared.supportsMultipleScenes
        additionalTrailingNavigationBarButtonItems = [.more { MainMenu.browser }]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    static func open(_ url: URL, from browser: DocumentBrowser? = nil) {
        if let shown = SceneDelegate.all.first(where: { $0.browser.reader?.document.fileURL.standardizedFileURL == url.standardizedFileURL }),
           let session = shown.window?.windowScene?.session {
            return UIApplication.shared.requestSceneSessionActivation(session, userActivity: nil, options: nil)
        }
        guard let browser = browser ?? SceneDelegate.active?.browser else { return }
        if browser.reader == nil, !browser.opening {
            browser.present(url)
        } else if UIApplication.shared.supportsMultipleScenes {
            UIApplication.shared.requestSceneSessionActivation(nil, userActivity: _activity(url), options: nil) { fail($0) }
        } else {
            browser.reader?.close { browser.present(url) }
        }
    }

    static func pick() {
        guard let browser = SceneDelegate.active?.browser else { return }
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.pdf])
        picker.allowsMultipleSelection = true
        Task { await DocumentPicker.present(picker).forEach { open($0, from: browser) } }
    }

    fileprivate static func _activity(_ url: URL) -> NSUserActivity? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let bookmark = try? url.bookmarkData() else { return nil }
        let activity = NSUserActivity(activityType: activityType)
        activity.userInfo = [bookmarkKey: bookmark]
        return activity
    }

    fileprivate static func _url(_ activity: NSUserActivity) -> URL? {
        guard activity.activityType == activityType, let bookmark = activity.userInfo?[bookmarkKey] as? Data else { return nil }
        var stale = false
        return try? URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &stale)
    }

    static func fail(_ error: (any Error)?) {
        Task { _ = await Alert.show(String(localized: "Can't Open PDF"), info: error?.localizedDescription ?? "") }
    }

    func present(_ url: URL) {
        nonisolated(unsafe) let document = PDFFileDocument(fileURL: url)
        opening = true
        document.open { [weak self] opened in
            MainActor.assumeIsolated {
                self?.opening = false
                guard opened else { return Self.fail(document.failure) }
                let reader = ReaderController(document: document)
                self?.reader = reader
                self?.presentAfterTransition(reader)
            }
        }
    }

    func documentBrowser(
        _ controller: UIDocumentBrowserViewController,
        didRequestDocumentCreationWithHandler importHandler: @escaping (URL?, UIDocumentBrowserViewController.ImportMode) -> Void
    ) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        guard let url = try? PDFFileDocument.write(PDFFileDocument.blank, in: folder) else { return importHandler(nil, .none) }
        importHandler(url, .move)
    }

    func documentBrowser(_ controller: UIDocumentBrowserViewController, didPickDocumentsAt urls: [URL]) {
        urls.forEach { Self.open($0, from: self) }
    }

    func documentBrowser(_ controller: UIDocumentBrowserViewController, didImportDocumentAt source: URL, toDestinationURL destination: URL) {
        Self.open(destination, from: self)
    }

    func documentBrowser(_ controller: UIDocumentBrowserViewController, failedToImportDocumentAt url: URL, error: (any Error)?) {
        Self.fail(error)
    }
}
#endif
