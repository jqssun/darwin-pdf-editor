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
        PrintScaleField(percent: $percent)
            .disabled(!custom)
    }
}

final class PrintRenderer: UIPrintPageRenderer {
    private let drawing: PageDrawing
    private let count: Int

    @MainActor
    private init(_ drawing: PageDrawing) {
        self.drawing = drawing
        count = drawing.doc.pageCount
    }

    @MainActor
    static func present(_ drawing: PageDrawing, name: String, from item: UIBarButtonItem, on presenter: Presenter?) {
        guard drawing.content != nil else { return }
        let info = UIPrintInfo.printInfo()
        info.jobName = name
        info.outputType = .general
        let controller = UIPrintInteractionController.shared
        controller.printInfo = info
        controller.printPageRenderer = PrintRenderer(drawing)
        controller.showsPaperSelectionForLoadedPapers = true
        if presenter?.traitCollection.horizontalSizeClass == .regular {
            _ = controller.present(from: item, animated: true)
        } else {
            _ = controller.present(animated: true)
        }
    }

    override var numberOfPages: Int {
        count
    }

    override func drawPage(at index: Int, in rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        let paper = paperRect, printable = printableRect
        let area = CGRect(x: printable.minX, y: paper.height - printable.maxY, width: printable.width, height: printable.height)
        Self._onMain { [drawing] in
            guard let page = drawing.doc.page(at: index) else { return }
            context.saveGState()
            context.translateBy(x: 0, y: paper.height)
            context.scaleBy(x: 1, y: -1)
            PrintSettings.place(page.displaySize, in: area, context: context) { drawing.draw(page, printing: true, in: context) }
            context.restoreGState()
        }
    }

    private static func _onMain(_ body: sending @MainActor () -> Void) {
        if Thread.isMainThread {
            MainActor.assumeIsolated(body)
        } else {
            DispatchQueue.main.sync { MainActor.assumeIsolated(body) }
        }
    }
}
#endif
