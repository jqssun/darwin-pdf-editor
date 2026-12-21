#if os(macOS)
import SwiftUI

extension PrintSettings {
    @MainActor
    static func operation(for editor: DocumentEditor, name: String) -> NSPrintOperation {
        let info = NSPrintInfo.shared.copy() as? NSPrintInfo ?? NSPrintInfo()
        info.topMargin = 0
        info.bottomMargin = 0
        info.leftMargin = 0
        info.rightMargin = 0
        info.isHorizontallyCentered = false
        info.isVerticallyCentered = false
        let operation = NSPrintOperation(view: PrintView(drawing: PageDrawing(editor: editor)), printInfo: info)
        operation.jobTitle = name
        operation.printPanel.options.formUnion([.showsPaperSize, .showsOrientation, .showsPreview])
        operation.printPanel.addAccessoryController(PrintScaleController())
        return operation
    }
}

final class PrintView: NSView {
    private let drawing: PageDrawing
    private var index = 0

    init(drawing: PageDrawing) {
        self.drawing = drawing
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func knowsPageRange(_ range: NSRangePointer) -> Bool {
        setFrameSize(NSPrintOperation.current?.printInfo.paperSize ?? .zero)
        range.pointee = NSRange(location: 1, length: drawing.doc.pageCount)
        return true
    }

    override func rectForPage(_ page: Int) -> NSRect {
        index = page - 1
        return bounds
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let page = drawing.doc.page(at: index), let context = NSGraphicsContext.current?.cgContext else { return }
        let area = NSPrintOperation.current?.printInfo.imageablePageBounds ?? bounds
        PrintSettings.place(page.displaySize, in: area, context: context) { drawing.draw(page, printing: true, in: context) }
    }
}

final class PrintScaleController: NSViewController, NSPrintPanelAccessorizing {
    @objc dynamic var custom = PrintSettings.custom {
        didSet {
            PrintSettings.custom = custom
            field.rootView = _field
        }
    }

    @objc dynamic var percent = PrintSettings.percent {
        didSet {
            PrintSettings.percent = percent
            field.rootView = _field
        }
    }

    private lazy var field = NSHostingView(rootView: _field)

    override func loadView() {
        let fit = NSButton(radioButtonWithTitle: PrintSettings.fitTitle, target: self, action: #selector(_choose))
        let scale = NSButton(radioButtonWithTitle: PrintSettings.scaleTitle, target: self, action: #selector(_choose))
        scale.tag = 1
        (custom ? scale : fit).state = .on
        let row = NSStackView(views: [scale, field])
        let stack = NSStackView(views: [fit, row])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 20, bottom: 12, right: 20)
        view = stack
    }

    func localizedSummaryItems() -> [[NSPrintPanel.AccessorySummaryKey: String]] {
        [[.itemName: PrintSettings.title, .itemDescription: PrintSettings.summary(custom ? percent : nil)]]
    }

    func keyPathsForValuesAffectingPreview() -> Set<String> {
        [#keyPath(custom), #keyPath(percent)]
    }

    private var _field: _ScaleField {
        _ScaleField(custom: custom, percent: Binding { [weak self] in self?.percent ?? PrintSettings.fallback } set: { [weak self] in self?.percent = $0 })
    }

    @objc private func _choose(_ sender: NSButton) {
        custom = sender.tag == 1
    }
}

private struct _ScaleField: View {
    let custom: Bool
    let percent: Binding<Double>

    var body: some View {
        PrintScaleField(percent: percent)
            .labelsHidden()
            .disabled(!custom)
    }
}
#endif
