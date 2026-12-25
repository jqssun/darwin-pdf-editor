import CoreGraphics
import Foundation

extension PDFFileDocument {
    nonisolated func _load(_ data: Data) throws {
        do {
            doc = try Doc(data: data)
        } catch is PDFFileReader.Locked {
            doc = nil
        } catch {
            throw CocoaError(.fileReadUnknown, userInfo: [NSLocalizedFailureReasonErrorKey: Self.reason(for: error)])
        }
        self.data = data
    }

    nonisolated static func reason(for error: any Error) -> String {
        switch error {
        case is PDFFileReader.Locked: String(localized: "The password is incorrect.")
        case let refused as SecurityHandler.Unsupported where refused.certificate: String(localized: "The PDF is encrypted with a certificate.")
        case is SecurityHandler.Unsupported: String(localized: "The PDF uses an unsupported encryption method.")
        default: String(localized: "The file is damaged or isn’t a PDF.")
        }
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
