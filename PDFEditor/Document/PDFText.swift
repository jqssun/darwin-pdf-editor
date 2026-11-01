import Foundation
import PDFKit

enum PDFText {
    static func pages(of data: Data, password: String = "", isCancelled: @Sendable () -> Bool) -> [String] {
        if isCancelled() { return [] }
        guard let document = PDFDocument(data: data) else { return [] }
        document.unlock(withPassword: password)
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
