import Foundation

@MainActor
enum ScanCommands {
    static var nodes: [MenuNode] {
        [
            .command(String(localized: "New from Clipboard"), #selector(AppTarget.newFromClipboard(_:))),
            .command(String(localized: "New from Images…"), #selector(AppTarget.newFromImages(_:)))
        ] + _device
    }
}

extension AppTarget {
    @objc func newFromClipboard(_ sender: Any?) {
        guard let data = ImagePDF.clipboard else { return Platform.beep() }
        open(untitled: data)
    }

    @objc func newFromImages(_ sender: Any?) {
        Task {
            let urls = await ImagePicker.urls(message: String(localized: "Select images to turn into PDF."), multiple: true, on: presenter)
            guard !urls.isEmpty, let data = ImagePDF.make(urls: urls) else { return }
            open(untitled: data)
        }
    }
}
