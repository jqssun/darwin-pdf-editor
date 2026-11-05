#if os(iOS)
import SwiftUI
import UIKit

struct PrintScaleForm: View {
    @AppStorage(PrintSettings.customKey) private var custom = false
    @AppStorage(PrintSettings.scaleKey) private var percent = PrintSettings.fallback

    var body: some View {
        MenuPicker(selection: $custom) {
            Text(PrintSettings.fitTitle).tag(false)
            Text(PrintSettings.summary(percent)).tag(true)
        } label: {
            Text(PrintSettings.title)
        }
        LabeledContent {
            HStack {
                TextField("", value: $percent, formatter: PrintSettings.formatter)
                    .multilineTextAlignment(.trailing)
                Text(PrintSettings.percentSign)
            }
        } label: {
            Text(PrintSettings.scaleTitle)
        }
        .disabled(!custom)
    }
}

final class PrintRenderer: UIPrintPageRenderer {
    private let pdf: CGPDFDocument

    private init(_ pdf: CGPDFDocument) {
        self.pdf = pdf
    }

    @MainActor
    static func present(_ drawing: PageDrawing, name: String) {
        guard let canvas = PDFCanvas() else { return }
        for page in drawing.doc.pages {
            canvas.page(CGRect(origin: .zero, size: page.displaySize)) { drawing.draw(page, printing: true, in: $0) }
        }
        guard let pdf = CGPDFDocument.open(canvas.finish()) else { return }
        let info = UIPrintInfo.printInfo()
        info.jobName = name
        info.outputType = .general
        let controller = UIPrintInteractionController.shared
        controller.printInfo = info
        controller.printPageRenderer = PrintRenderer(pdf)
        controller.showsPaperSelectionForLoadedPapers = true
        if UIDevice.current.userInterfaceIdiom == .pad, let view = UIViewController.top?.view {
            _ = controller.present(from: CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1), in: view, animated: true)
        } else {
            _ = controller.present(animated: true)
        }
    }

    override var numberOfPages: Int {
        pdf.numberOfPages
    }

    override func drawPage(at index: Int, in rect: CGRect) {
        guard let page = pdf.page(at: index + 1), let context = UIGraphicsGetCurrentContext() else { return }
        let paper = paperRect, printable = printableRect
        let area = CGRect(x: printable.minX, y: paper.height - printable.maxY, width: printable.width, height: printable.height)
        context.saveGState()
        context.translateBy(x: 0, y: paper.height)
        context.scaleBy(x: 1, y: -1)
        PrintSettings.place(page.getBoxRect(.mediaBox).size, in: area, context: context) { context.drawPDFPage(page) }
        context.restoreGState()
    }
}
#endif
