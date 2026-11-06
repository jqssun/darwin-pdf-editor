#if os(iOS)
import SwiftUI
import UIKit

struct PrintScaleForm: View {
    @AppStorage(PrintSettings.customKey) private var custom = false
    @AppStorage(PrintSettings.scaleKey) private var percent = PrintSettings.fallback
    @State private var text = ""

    var body: some View {
        MenuPicker(selection: $custom) {
            Text(PrintSettings.fitTitle).tag(false)
            Text(PrintSettings.summary(percent)).tag(true)
        } label: {
            Text(PrintSettings.title)
        }
        LabeledContent {
            HStack {
                TextField("", text: $text)
                    .multilineTextAlignment(.trailing)
                    .onChange(of: text) { PrintSettings.parse($0).map { percent = $0 } }
                Text(PrintSettings.percentSign)
            }
        } label: {
            Text(PrintSettings.scaleTitle)
        }
        .disabled(!custom)
        .onAppear { text = PrintSettings.formatter.string(for: percent) ?? "" }
    }
}

final class PrintRenderer: UIPrintPageRenderer {
    private struct _Page {
        let pdf: CGPDFDocument
        let number: Int
        let size: CGSize
        let transform: CGAffineTransform
        let crop: CGRect?
    }

    private let pages: [_Page]

    private init(_ pages: [_Page]) {
        self.pages = pages
    }

    @MainActor
    static func present(_ drawing: PageDrawing, name: String, from item: UIBarButtonItem, on presenter: Presenter?) {
        guard let source = drawing.content else { return }
        let pages = drawing.doc.pages, marked = pages.map { $0.annots.contains(where: PageDrawing.prints) }
        var flat: CGPDFDocument?
        if marked.contains(true), let canvas = PDFCanvas() {
            for (page, mark) in zip(pages, marked) where mark {
                canvas.page(CGRect(origin: .zero, size: page.displaySize)) { drawing.draw(page, printing: true, in: $0) }
            }
            flat = CGPDFDocument.open(canvas.finish())
        }
        var next = 0
        let jobs = zip(pages, marked).compactMap { page, mark -> _Page? in
            guard mark else {
                return page.index.map {
                    _Page(pdf: source, number: $0 + 1, size: page.displaySize, transform: page.transform, crop: page.cropBox)
                }
            }
            next += 1
            return flat.map { _Page(pdf: $0, number: next, size: page.displaySize, transform: .identity, crop: nil) }
        }
        let info = UIPrintInfo.printInfo()
        info.jobName = name
        info.outputType = .general
        let controller = UIPrintInteractionController.shared
        controller.printInfo = info
        controller.printPageRenderer = PrintRenderer(jobs)
        controller.showsPaperSelectionForLoadedPapers = true
        if presenter?.traitCollection.horizontalSizeClass == .regular {
            _ = controller.present(from: item, animated: true)
        } else {
            _ = controller.present(animated: true)
        }
    }

    override var numberOfPages: Int {
        pages.count
    }

    override func drawPage(at index: Int, in rect: CGRect) {
        guard pages.indices.contains(index), let context = UIGraphicsGetCurrentContext() else { return }
        let page = pages[index]
        guard let source = page.pdf.page(at: page.number) else { return }
        let paper = paperRect, printable = printableRect
        let area = CGRect(x: printable.minX, y: paper.height - printable.maxY, width: printable.width, height: printable.height)
        context.saveGState()
        context.translateBy(x: 0, y: paper.height)
        context.scaleBy(x: 1, y: -1)
        PrintSettings.place(page.size, in: area, context: context) {
            PageDrawing.paint(page.transform, crop: page.crop, in: context) { context.drawPDFPage(source) }
        }
        context.restoreGState()
    }
}
#endif
