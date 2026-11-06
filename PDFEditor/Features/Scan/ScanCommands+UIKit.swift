#if os(iOS)
import SwiftUI
import UIKit
import VisionKit

extension ScanCommands {
    static var _device: [MenuNode] {
        guard VNDocumentCameraViewController.isSupported else { return [] }
        return [.command(String(localized: "Scan Documents…"), #selector(DocumentBrowser.scanDocuments(_:)), symbol: "doc.viewfinder")]
    }
}

extension DocumentBrowser {
    @objc func scanDocuments(_ sender: Any?) {
        Task {
            let images = await DocumentScanner.scan(on: self)
            guard !images.isEmpty else { return }
            let paper = PaperSize.local.points
            let sheet = Sheet.show(ProgressView("Creating PDF…").padding(24), on: self)
            let data = await Task.detached { ImagePDF.make(scans: images, paper: paper) }.value
            await sheet.close()
            guard let data else { return }
            open(untitled: data)
        }
    }
}

@MainActor
private final class DocumentScanner: NSObject, @preconcurrency VNDocumentCameraViewControllerDelegate {
    private var done: CheckedContinuation<[CGImage], Never>?
    private let presenter: Presenter

    private init(presenter: Presenter) {
        self.presenter = presenter
    }

    static func scan(on presenter: Presenter) async -> [CGImage] {
        await DocumentScanner(presenter: presenter)._scan()
    }

    private func _scan() async -> [CGImage] {
        let camera = VNDocumentCameraViewController()
        camera.delegate = self
        return await withCheckedContinuation { done in
            self.done = done
            presenter.top.presentAfterTransition(camera)
        }
    }

    func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
        _finish(controller, (0 ..< scan.pageCount).compactMap { scan.imageOfPage(at: $0).cgImage })
    }

    func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
        _finish(controller, [])
    }

    func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) {
        _finish(controller, [])
        Task { _ = await AlertPanel.show(error.localizedDescription, on: presenter) }
    }

    private func _finish(_ controller: VNDocumentCameraViewController, _ images: [CGImage]) {
        let done = done
        self.done = nil
        controller.dismiss(animated: true) { done?.resume(returning: images) }
    }
}
#endif
