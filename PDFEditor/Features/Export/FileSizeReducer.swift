#if os(macOS)
import PDFKit
import Quartz
import SwiftUI

enum ReduceQuality: Int, CaseIterable, Identifiable {
    case lossless, high, medium, low

    static let key = "PDFEditor.export.reduceQuality"

    static var saved: ReduceQuality {
        let dpi = UserDefaults.standard.object(forKey: key) as? Int
        return allCases.first { $0.dpi == dpi } ?? .medium
    }

    var id: Self {
        self
    }

    var dpi: Int {
        [0, 300, 150, 72][rawValue]
    }

    var title: LocalizedStringKey {
        switch self {
        case .lossless: "Lossless"
        case .high: "High"
        case .medium: "Medium"
        case .low: "Low"
        }
    }
}

enum FileSizeReducer {
    static let jpegQuality = 0.5

    static func reduce(_ data: Data, password: String = "", to quality: ReduceQuality) -> Data? {
        guard let document = PDFDocument(data: data) else { return nil }
        document.unlock(withPassword: password)
        var options: [PDFDocumentWriteOption: Any] = [:]
        if quality != .lossless, let filter = _filter(dpi: quality.dpi) {
            options[PDFDocumentWriteOption(rawValue: "QuartzFilter")] = filter
        }
        guard let out = document.dataRepresentation(options: options), out.count < data.count else { return nil }
        return out
    }

    private static func _filter(dpi: Int) -> QuartzFilter? {
        QuartzFilter(properties: [
            "Domains": ["Applications": true],
            "FilterType": 1,
            "Name": "Reduce File Size",
            "FilterData": ["ColorSettings": ["ImageSettings": [
                "Compression Quality": jpegQuality,
                "ImageCompression": "ImageJPEGCompress",
                "ImageScaleSettings": ["ImageResolution": dpi, "ImageScaleInterpolate": true]
            ]]]
        ])
    }
}
#endif
