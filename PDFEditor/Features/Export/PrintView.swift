import AppKit
import PDFKit

struct PrintLayout {
    let rotated: Bool
    let scale: CGFloat
    let transform: CGAffineTransform

    init(page: CGSize, area: CGRect, scale custom: CGFloat?, autoRotate: Bool = true) {
        rotated = autoRotate && (page.width > page.height) != (area.width > area.height)
        let size = rotated ? CGSize(width: page.height, height: page.width) : page
        scale = custom ?? min(area.width / size.width, area.height / size.height)
        var transform = CGAffineTransform(translationX: area.midX - size.width * scale / 2, y: area.midY - size.height * scale / 2)
            .scaledBy(x: scale, y: scale)
        if rotated {
            transform = transform.translatedBy(x: 0, y: page.width).rotated(by: -.pi / 2)
        }
        self.transform = transform
    }
}

enum PrintSettings {
    static let customKey = "PDFEditor.export.customPrintScale"
    static let scaleKey = "PDFEditor.export.printScale"

    static var custom: Bool {
        get { UserDefaults.standard.bool(forKey: customKey) }
        set { UserDefaults.standard.set(newValue, forKey: customKey) }
    }

    static var percent: Double {
        get { (UserDefaults.standard.object(forKey: scaleKey) as? Double) ?? 100 }
        set { UserDefaults.standard.set(newValue, forKey: scaleKey) }
    }

    @MainActor
    static func operation(for document: PDFDocument, name: String) -> NSPrintOperation? {
        guard let copy = document.dataRepresentation().flatMap(PDFDocument.init(data:)) else { return nil }
        for index in 0 ..< copy.pageCount {
            for annotation in copy.page(at: index)?.annotations ?? [] where !annotation.shouldPrint {
                annotation.shouldDisplay = false
            }
        }
        let info = NSPrintInfo.shared.copy() as? NSPrintInfo ?? NSPrintInfo()
        info.topMargin = 0
        info.bottomMargin = 0
        info.leftMargin = 0
        info.rightMargin = 0
        info.isHorizontallyCentered = false
        info.isVerticallyCentered = false
        let operation = NSPrintOperation(view: PrintView(document: copy), printInfo: info)
        operation.jobTitle = name
        operation.printPanel.options.formUnion([.showsPaperSize, .showsOrientation, .showsPreview])
        operation.printPanel.addAccessoryController(PrintScaleController())
        return operation
    }
}

final class PrintView: NSView {
    private let document: PDFDocument
    private var index = 0

    init(document: PDFDocument) {
        self.document = document
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func knowsPageRange(_ range: NSRangePointer) -> Bool {
        setFrameSize(NSPrintOperation.current?.printInfo.paperSize ?? .zero)
        range.pointee = NSRange(location: 1, length: document.pageCount)
        return true
    }

    override func rectForPage(_ page: Int) -> NSRect {
        index = page - 1
        return bounds
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let page = document.page(at: index), let context = NSGraphicsContext.current?.cgContext else { return }
        let area = NSPrintOperation.current?.printInfo.imageablePageBounds ?? bounds
        let layout = PrintLayout(page: page.displaySize, area: area, scale: PrintSettings.custom ? PrintSettings.percent / 100 : nil)
        context.saveGState()
        context.concatenate(layout.transform)
        page.draw(with: .cropBox, to: context)
        context.restoreGState()
    }
}

final class PrintScaleController: NSViewController, NSPrintPanelAccessorizing {
    @objc dynamic var custom = PrintSettings.custom {
        didSet {
            PrintSettings.custom = custom
            field.isEnabled = custom
        }
    }

    @objc dynamic var percent = PrintSettings.percent {
        didSet { PrintSettings.percent = percent }
    }

    private let field = NSTextField()

    override func loadView() {
        let fit = NSButton(radioButtonWithTitle: String(localized: "Scale to Fit"), target: self, action: #selector(_choose))
        let scale = NSButton(radioButtonWithTitle: String(localized: "Scale:"), target: self, action: #selector(_choose))
        scale.tag = 1
        (custom ? scale : fit).state = .on
        let formatter = NumberFormatter()
        formatter.minimum = 1
        formatter.maximum = 1000
        field.formatter = formatter
        field.doubleValue = percent
        field.isEnabled = custom
        field.target = self
        field.action = #selector(_edit)
        field.widthAnchor.constraint(equalToConstant: 56).isActive = true
        let row = NSStackView(views: [scale, field, NSTextField(labelWithString: "%")])
        let stack = NSStackView(views: [fit, row])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 20, bottom: 12, right: 20)
        view = stack
    }

    func localizedSummaryItems() -> [[NSPrintPanel.AccessorySummaryKey: String]] {
        let value = custom ? percent.formatted(.number) + "%" : String(localized: "Scale to Fit")
        return [[.itemName: String(localized: "Scale"), .itemDescription: value]]
    }

    func keyPathsForValuesAffectingPreview() -> Set<String> {
        [#keyPath(custom), #keyPath(percent)]
    }

    @objc private func _choose(_ sender: NSButton) {
        custom = sender.tag == 1
    }

    @objc private func _edit(_ sender: NSTextField) {
        percent = sender.doubleValue
    }
}
