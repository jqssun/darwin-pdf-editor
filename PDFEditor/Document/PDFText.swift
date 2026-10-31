import Foundation
import PDFKit

enum PDFText {
    static func pages(at url: URL, isCancelled: @Sendable () -> Bool) -> [String] {
        if isCancelled() { return [] }
        guard let document = PDFDocument(url: url) else { return [] }
        var pages: [String] = []
        pages.reserveCapacity(document.pageCount)
        for index in 0 ..< document.pageCount {
            let text = autoreleasepool { document.page(at: index)?.string ?? "" }
            pages.append(text)
            if isCancelled() { return pages }
        }
        return pages
    }
}
