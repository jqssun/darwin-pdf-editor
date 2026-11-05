import SwiftUI

@MainActor
enum PageResize {
    static func present(_ editor: DocumentEditor, current: Int) {
        Sheet.present { PageResizeSheet(editor: editor, current: current, close: $0) }
    }

    static func resize(_ page: Page, to size: CGSize) throws {
        let shown = page.displaySize
        let turned = (size.width > size.height) != (shown.width > shown.height) ? CGSize(width: size.height, height: size.width) : size
        let target = page.rotation % 180 == 0 ? turned : CGSize(width: turned.height, height: turned.width)
        let old = page.cropBox
        let box = CGRect(x: old.midX - target.width / 2, y: old.midY - target.height / 2, width: target.width, height: target.height)
        let scale = min(target.width / old.width, target.height / old.height)
        let map = CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: old.midX * (1 - scale), ty: old.midY * (1 - scale))
        var builder = try PageBuilder(PageContent(page: page))
        builder.frame = (map, old)
        try builder.build()
        for annot in page.annots where annot.subtype != "Popup" || annot.parent == nil {
            let shape = AnnotationShape(annot)
            shape.apply(to: annot, bounds: shape.bounds.applying(map))
        }
        page.setBox("MediaBox", to: box)
        page.setBox("CropBox", to: box)
    }

    static func key(_ size: CGSize) -> [Int] {
        [size.width, size.height].map { Int($0.rounded()) }.sorted()
    }
}

private struct PageResizeSheet: View {
    let editor: DocumentEditor
    let current: Int
    let close: () -> Void
    private let mixed: Bool
    @State private var paper: PaperSize
    @State private var custom: CGSize
    @State private var unit = UnitLength.paper
    @State private var range = PageRange.all
    @State private var from: Int
    @State private var to: Int
    @State private var working = false

    init(editor: DocumentEditor, current: Int, close: @escaping () -> Void) {
        self.editor = editor
        self.current = current
        self.close = close
        mixed = Set(editor.doc.pages.map { PageResize.key($0.cropBox.size) }).count > 1
        let size = editor.doc.page(at: current)?.displaySize ?? .zero
        _paper = State(initialValue: PaperSize.presets.first { $0.points.map(PageResize.key) == PageResize.key(size) } ?? .custom)
        _custom = State(initialValue: size)
        _from = State(initialValue: current + 1)
        _to = State(initialValue: editor.doc.pageCount)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Page Resize")
                .font(.headline)
            if mixed {
                Label("Match varying page sizes for a cleaner document.", systemImage: "info.circle")
                    .foregroundStyle(.secondary)
            }
            GroupBox("New page size") {
                VStack(alignment: .leading) {
                    MenuPicker("Page Size", selection: $paper) {
                        ForEach(PaperSize.presets) { Text($0.title).tag($0) }
                        Divider()
                        Text("Custom Size").tag(PaperSize.custom)
                    }
                    .labelsHidden()
                    if paper == .custom {
                        HStack(spacing: 4) {
                            PaperFields(size: $custom, unit: unit)
                            MenuPicker("Units", selection: $unit) {
                                Text("Inches").tag(UnitLength.inches)
                                Text("Millimeter").tag(UnitLength.millimeters)
                                Text("Centimeter").tag(UnitLength.centimeters)
                            }
                            .labelsHidden()
                            .fixedSize()
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            GroupBox("Apply to pages") {
                PageRangePicker(range: $range, from: $from, to: $to, count: editor.doc.pageCount)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                if working {
                    ProgressView()
                        .controlSize(.small)
                    Text("Updating Page Size…")
                }
                Spacer()
                Button("Cancel", role: .cancel, action: close)
                    .keyboardShortcut(.cancelAction)
                Button("Apply", action: _apply)
                    .keyboardShortcut(.defaultAction)
                    .disabled(_pages.isEmpty)
            }
            .disabled(working)
        }
        .padding(20)
        .sheetWidth(380)
    }

    private var _pages: [Int] {
        range.pages(count: editor.doc.pageCount, current: current, from: from, to: to)
    }

    private func _apply() {
        let size = paper.points ?? custom, pages = _pages.compactMap(editor.doc.page(at:)), editor = editor
        working = true
        DispatchQueue.main.async {
            let done: Bool
            do {
                try editor.perform(String(localized: "Page Resize")) {
                    for page in pages {
                        try PageResize.resize(page, to: size)
                    }
                }
                done = true
            } catch {
                done = false
                Platform.beep()
            }
            close()
            #if os(macOS)
            guard done, let window = NSApp.mainWindow else { return }
            let alert = NSAlert()
            alert.messageText = String(localized: "The page size in the document is updated")
            alert.beginSheetModal(for: window)
            #else
            guard done else { return }
            Task { _ = await Alert.show(String(localized: "The page size in the document is updated")) }
            #endif
        }
    }
}
