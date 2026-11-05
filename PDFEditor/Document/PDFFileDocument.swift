import CoreGraphics
import Foundation

extension PDFFileDocument {
    nonisolated func _load(_ data: Data) throws {
        do {
            doc = try Doc(data: data)
        } catch is PDFFileReader.Locked {
            doc = nil
        } catch {
            throw CocoaError(.fileReadCorruptFile)
        }
        self.data = data
    }

    nonisolated func _contents() throws -> Data {
        guard let doc else { return data ?? Data() }
        return try doc.saved()
    }

    var title: String {
        let url: URL? = fileURL
        return url?.deletingPathExtension().lastPathComponent ?? String(localized: "Untitled")
    }

    @MainActor
    static var blank: Data {
        PDFCanvas.page(CGRect(origin: .zero, size: paper)) { _ in } ?? Data()
    }
}
