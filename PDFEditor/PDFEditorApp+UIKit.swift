#if os(iOS)
import SwiftUI
import UIKit
import UniformTypeIdentifiers

typealias AppTarget = DocumentBrowser

@main
final class PDFEditorApp: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        MCPServer.shared.restore()
        return true
    }

    override func buildMenu(with builder: any UIMenuBuilder) {
        super.buildMenu(with: builder)
        MainMenu.build(builder)
    }
}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    let browser = DocumentBrowser()

    static var all: [SceneDelegate] {
        UIApplication.shared.connectedScenes.compactMap { $0.delegate as? SceneDelegate }
    }

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        window.rootViewController = browser
        window.makeKeyAndVisible()
        self.window = window
        if !options.urlContexts.isEmpty {
            self.scene(scene, openURLContexts: options.urlContexts)
        } else if let activity = options.userActivities.first ?? session.stateRestorationActivity, let url = DocumentBrowser._url(activity) {
            browser.present(url, password: activity.userInfo?[DocumentBrowser.passwordKey] as? String ?? "")
        }
    }

    func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) {
        for context in contexts {
            browser.revealDocument(at: context.url, importIfNeeded: true) { [browser] url, error in
                guard let url else { return DocumentBrowser.fail(error, on: browser) }
                browser.open(url)
            }
        }
    }

    func sceneDidEnterBackground(_ scene: UIScene) {
        browser.reader?._endEditing()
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
    fileprivate static let passwordKey = "password"

    weak var reader: ReaderController?
    private var opening = false

    init() {
        super.init(forOpening: [.pdf])
        delegate = self
        allowsDocumentCreation = true
        allowsPickingMultipleItems = UIApplication.shared.supportsMultipleScenes
        let title = String(localized: "More")
        let more = UIBarButtonItem(image: UIImage(systemName: "ellipsis.circle"), style: .plain, target: self, action: #selector(_more(_:)))
        more.accessibilityLabel = title
        if #available(iOS 16, *) {
            more.menuRepresentation = UIAction(title: title, image: more.image) { [weak self, weak more] _ in
                if let more { self?._more(more) }
            }
        }
        additionalTrailingNavigationBarButtonItems = [more]
    }

    @objc private func _more(_ item: UIBarButtonItem) {
        showSheet(MainMenu.browser, from: item)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    var presenter: Presenter? {
        self
    }

    @objc func showSettings(_ sender: Any?) {
        let host = UIHostingController(rootView: SettingsView())
        host.title = String(localized: "\(PDFEditorApp.name) Settings")
        host.navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak host] _ in
            host?.dismiss(animated: true)
        })
        let navigation = UINavigationController(rootViewController: host)
        navigation.modalPresentationStyle = .formSheet
        top.presentAfterTransition(navigation)
    }

    @objc func newDocument(_ sender: Any?) {
        open(untitled: PDFFileDocument.blank)
    }

    @objc func openDocument(_ sender: Any?) {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.pdf])
        picker.allowsMultipleSelection = true
        Task { await DocumentPicker.present(picker, on: self).forEach { open($0) } }
    }

    func open(untitled data: Data) {
        let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        guard let url = try? PDFFileDocument.write(data, in: folder) else { return Platform.beep() }
        open(url)
    }

    func open(_ url: URL, password: String = "") {
        if let shown = SceneDelegate.all.first(where: { $0.browser.reader?.document.fileURL.standardizedFileURL == url.standardizedFileURL }),
           let session = shown.window?.windowScene?.session {
            return UIApplication.shared.requestSceneSessionActivation(session, userActivity: nil, options: nil)
        }
        if reader == nil, !opening {
            present(url, password: password)
        } else if UIApplication.shared.supportsMultipleScenes {
            UIApplication.shared.requestSceneSessionActivation(nil, userActivity: Self._activity(url, password: password), options: nil) { [weak self] in
                Self.fail($0, on: self)
            }
        } else {
            reader?.close { [weak self] in self?.present(url, password: password) }
        }
    }

    fileprivate static func _activity(_ url: URL, password: String = "") -> NSUserActivity? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let bookmark = try? url.bookmarkData() else { return nil }
        let activity = NSUserActivity(activityType: activityType)
        activity.userInfo = password.isEmpty ? [bookmarkKey: bookmark] : [bookmarkKey: bookmark, passwordKey: password]
        return activity
    }

    fileprivate static func _url(_ activity: NSUserActivity) -> URL? {
        guard activity.activityType == activityType, let bookmark = activity.userInfo?[bookmarkKey] as? Data else { return nil }
        var stale = false
        return try? URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &stale)
    }

    static func fail(_ error: (any Error)?, saving: Bool = false, on presenter: Presenter?) {
        let title = saving ? String(localized: "Can't Save PDF") : String(localized: "Can't Open PDF")
        let info = (error as NSError?)?.localizedFailureReason ?? error?.localizedDescription ?? ""
        Task { _ = await AlertPanel.show(title, info: info, on: presenter) }
    }

    func present(_ url: URL, password: String = "") {
        nonisolated(unsafe) let document = PDFFileDocument(fileURL: url)
        document.password = password
        opening = true
        document.open { [weak self] opened in
            MainActor.assumeIsolated {
                self?.opening = false
                guard opened else { return Self.fail(document.failure, on: self) }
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
        urls.forEach { open($0) }
    }

    func documentBrowser(_ controller: UIDocumentBrowserViewController, didImportDocumentAt source: URL, toDestinationURL destination: URL) {
        open(destination)
    }

    func documentBrowser(_ controller: UIDocumentBrowserViewController, failedToImportDocumentAt url: URL, error: (any Error)?) {
        Self.fail(error, on: self)
    }
}
#endif
