import Foundation
#if os(macOS)
import AppKit
#else
import ImageIO
import UIKit
import VisionKit
#endif

@MainActor
enum ScanCommands {
    static var nodes: [MenuNode] {
        [
            .command(String(localized: "New from Clipboard"), #selector(PDFEditorApp.newFromClipboard(_:))),
            .command(String(localized: "New from Images…"), #selector(PDFEditorApp.newFromImages(_:)))
        ] + _device
    }

    #if os(macOS)
    private static var _device: [MenuNode] {
        let device = NSMenuItem()
        device.identifier = NSMenuItem.importFromDeviceIdentifier
        return [.system(device)]
    }
    #else
    private static var _device: [MenuNode] {
        guard VNDocumentCameraViewController.isSupported else { return [] }
        return [.command(String(localized: "Scan Documents…"), #selector(PDFEditorApp.scanDocuments(_:)), symbol: "doc.viewfinder")]
    }
    #endif
}

@MainActor
enum ScanMenu {
    static var nodes: [MenuNode] {
        ScanTool.allCases.map { .command($0.name, #selector(ReaderController.scanTool(_:)), tag: $0.tag) }
    }
}

extension PDFEditorApp {
    @objc func newFromClipboard(_ sender: Any?) {
        guard let data = ImagePDF.clipboard else { return Platform.beep() }
        PDFFileDocument.open(untitled: data)
    }

    @objc func newFromImages(_ sender: Any?) {
        Task {
            let urls = await ImagePicker.urls(message: String(localized: "Select images to turn into PDF."), multiple: true)
            guard !urls.isEmpty, let data = ImagePDF.make(urls: urls) else { return }
            PDFFileDocument.open(untitled: data)
        }
    }

    #if os(iOS)
    @objc func scanDocuments(_ sender: Any?) {
        DocumentScanner.present()
    }
    #endif
}

extension ReaderController {
    @objc func scanTool(_ sender: Any?) {
        model.editor?.session(ScanSession.self).select(ScanTool(tag: MenuSender.tag(of: sender)))
    }
}

#if os(iOS)
@MainActor
final class DocumentScanner: NSObject, @preconcurrency VNDocumentCameraViewControllerDelegate {
    private static var active: DocumentScanner?

    static func present() {
        guard let top = UIViewController.top else { return }
        let scanner = DocumentScanner()
        let camera = VNDocumentCameraViewController()
        camera.delegate = scanner
        active = scanner
        top.present(camera, animated: true)
    }

    func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
        let pages = (0 ..< scan.pageCount).compactMap { scan.imageOfPage(at: $0).cgImage?.data(as: .jpeg, quality: Exporter.jpegQuality) }
        _close(controller)
        guard let data = ImagePDF.make(pages.compactMap { CGImageSourceCreateWithData($0 as CFData, nil) }) else { return }
        PDFFileDocument.open(untitled: data)
    }

    func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
        _close(controller)
    }

    func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) {
        _close(controller)
        Task { _ = await Alert.show(error.localizedDescription) }
    }

    private func _close(_ controller: VNDocumentCameraViewController) {
        controller.dismiss(animated: true)
        Self.active = nil
    }
}
#endif
