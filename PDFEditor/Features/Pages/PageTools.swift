import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct PageTools {
    let model: ReaderModel
    let editor: DocumentEditor

    static var canPaste: Bool {
        NSPasteboard.general.availableType(from: [.pdf]) != nil
    }

    var canEdit: Bool {
        !targets.isEmpty
    }

    var canDelete: Bool {
        canEdit && targets.count < doc.pageCount
    }

    var target: Int? {
        targets.first
    }

    private var targets: IndexSet {
        model.contactSheet ? model.selection : IndexSet(integer: model.currentPage).filteredIndexSet { $0 < doc.pageCount }
    }

    private var doc: Doc {
        editor.doc
    }

    private var pages: [Page] {
        targets.compactMap(doc.page(at:))
    }

    private var after: Int {
        min((targets.last ?? 0) + 1, doc.pageCount)
    }

    func insert() {
        guard let source = doc.page(at: after - 1) else { return }
        var dict: [String: PDFValue] = ["Type": .name("Page"), "MediaBox": .rect(source.mediaBox), "Resources": .dict([:])]
        if source.attribute("CropBox") != nil { dict["CropBox"] = .rect(source.cropBox) }
        if source.rotation != 0 { dict["Rotate"] = .int(source.rotation) }
        let index = after
        editor.perform(String(localized: "Insert Page")) { doc.insert([editor.store.add(.dict(dict))], at: index) }
        model.select([index])
    }

    func append() {
        let actions = ExportActions(editor: editor, name: model.fileName)
        Task {
            guard let source = await actions.pickDocument() else { return }
            _import(source, at: doc.pageCount, name: String(localized: "Append File"))
        }
    }

    func rotate(by degrees: Int) {
        Self.rotate(pages, by: degrees, name: String(localized: "Rotate"), editor: editor)
    }

    static func rotate(_ pages: [Page], by degrees: Int, name: String, editor: DocumentEditor) {
        guard !pages.isEmpty else { return }
        editor.perform(name) {
            for page in pages {
                page.setRotation(page.rotation + degrees)
            }
        }
    }

    func copy() {
        let pages = pages
        guard !pages.isEmpty else { return }
        NSPasteboard.general.write(pages: Doc.extracted(pages), image: .png)
        model.objectWillChange.send()
    }

    func cut() {
        guard canDelete else { return }
        copy()
        delete(name: String(localized: "Cut"))
    }

    func paste() {
        guard let data = NSPasteboard.general.data(forType: .pdf), let source = try? Doc(data: data) else { return NSSound.beep() }
        _import(source, at: after, name: String(localized: "Paste"))
    }

    func extract() {
        let pages = pages
        guard !pages.isEmpty else { return }
        ExportActions(editor: editor, name: model.fileName).extract(Doc.extracted(pages), name: _extractName)
    }

    func delete(name: String = String(localized: "Delete")) {
        let pages = pages
        guard canDelete, let first = targets.first else { return }
        editor.perform(name) { doc.remove(pages) }
        model.select([min(first, doc.pageCount - 1)])
    }

    private func _import(_ source: Doc, at index: Int, name: String) {
        let count = doc.pageCount
        editor.perform(name) { doc.adopt(source, at: index) }
        model.select(IndexSet(index ..< index + doc.pageCount - count))
    }

    private var _extractName: String {
        let name = model.fileName, selection = targets
        if selection.count == 1, let page = selection.first {
            return String(localized: "\(name) page \(page + 1).\("pdf")")
        }
        let runs = selection.rangeView.map { run in
            run.count == 1 ? String(run.lowerBound + 1) : String(localized: "\(run.lowerBound + 1) - \(run.upperBound)")
        }
        return String(localized: "\(name) pages \(runs.joined(separator: ", ")).\("pdf")")
    }
}

struct PageButtons: View {
    @EnvironmentObject private var model: ReaderModel
    let editor: DocumentEditor
    @ObservedObject var session: PagesSession

    var body: some View {
        let tools = PageTools(model: model, editor: editor)
        Group {
            TitledButton(String(localized: "Insert page"), symbol: "plus.rectangle.portrait") { tools.insert() }
            TitledButton(String(localized: "Append file"), symbol: "doc.badge.plus") { tools.append() }
            TitledButton(String(localized: "Rotate"), symbol: "arrow.clockwise") { tools.rotate(by: 90) }
                .disabled(!tools.canEdit)
            TitledButton(String(localized: "Copy"), symbol: "doc.on.doc") { tools.copy() }
                .disabled(!tools.canEdit)
            TitledButton(String(localized: "Paste"), symbol: "doc.on.clipboard") { tools.paste() }
                .disabled(!PageTools.canPaste)
            TitledButton(String(localized: "Extract"), symbol: "rectangle.portrait.and.arrow.right") { tools.extract() }
                .disabled(!tools.canEdit)
            TitledButton(String(localized: "Delete"), symbol: "trash", tint: .systemRed) { tools.delete() }
                .disabled(!tools.canDelete)
            TitledButton(String(localized: "Page Resize"), symbol: "arrow.up.left.and.arrow.down.right") {
                PageResize.present(editor, current: model.currentPage)
            }
            if !model.contactSheet {
                ForEach(PagesTool.allCases, id: \.self) { tool in
                    ToolButton(tool.title, symbol: tool.symbol, selected: session.tool == tool) { session.toggle(tool) }
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.objectWillChange.send()
        }
        .alert(
            session.notice ?? "",
            isPresented: Binding(get: { session.notice != nil }, set: { if !$0 { session.notice = nil } })
        ) {
            Button("OK") { session.notice = nil }
        }
        if let job = session.job {
            JobProgress(job: job)
        }
    }
}

private struct TitledButton: NSViewRepresentable {
    private let title: String
    private let symbol: String
    private let tint: NSColor?
    private let action: () -> Void

    init(_ title: String, symbol: String, tint: NSColor? = nil, action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.tint = tint
        self.action = action
    }

    func makeNSView(context: Context) -> NSButton {
        var image = NSImage(systemSymbolName: symbol, accessibilityDescription: title) ?? NSImage()
        if let tint { image = image.withSymbolConfiguration(.init(paletteColors: [tint])) ?? image }
        let button = NSButton(title: title, image: image, target: context.coordinator, action: #selector(Coordinator.fire))
        button.isBordered = false
        button.imagePosition = .imageLeading
        button.toolTip = title
        return button
    }

    func updateNSView(_ button: NSButton, context: Context) {
        context.coordinator.action = action
        button.isEnabled = context.environment.isEnabled
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(action)
    }

    final class Coordinator: NSObject {
        var action: () -> Void

        init(_ action: @escaping () -> Void) {
            self.action = action
        }

        @objc func fire() {
            action()
        }
    }
}

extension NSPasteboard {
    func write(pages data: Data, image type: UTType) {
        let item = NSPasteboardItem()
        item.setData(data, forType: .pdf)
        if let page = PageRaster.open(data), let image = PageRaster.render(page, dpi: 72, gray: false)?.data(as: type, lzw: type == .tiff) {
            item.setData(image, forType: NSPasteboard.PasteboardType(type.identifier))
        }
        clearContents()
        writeObjects([item])
    }
}
