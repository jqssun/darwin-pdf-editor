import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import UIKit
#endif

@MainActor
struct PageTools {
    let model: ReaderModel
    let editor: DocumentEditor

    static var canPaste: Bool {
        Clipboard.general.contains([UTType.pdf.identifier])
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
        let index = after
        DigitalSigning.confirmChange(editor) {
            editor.perform(String(localized: "Insert Page")) { doc.insertBlank(at: index) }
            model.noteInserted(index ..< index + 1)
        }
    }

    func append() {
        let actions = ExportActions(editor)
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
        DigitalSigning.confirmChange(editor) {
            editor.perform(name) {
                for page in pages {
                    page.setRotation(page.rotation + degrees)
                }
            }
        }
    }

    func copy() {
        let pages = pages
        guard !pages.isEmpty else { return }
        Clipboard.general.write(pages: Doc.extracted(pages), image: .png)
        model.objectWillChange.send()
    }

    func cut() {
        guard canDelete else { return }
        DigitalSigning.confirmChange(editor) {
            copy()
            _delete(String(localized: "Cut"))
        }
    }

    func paste() {
        guard let data = Clipboard.general.data(UTType.pdf.identifier), let source = try? Doc(data: data) else { return Platform.beep() }
        _import(source, at: after, name: String(localized: "Paste"))
    }

    func extract() {
        let pages = pages
        guard !pages.isEmpty else { return }
        ExportActions(editor).extract(Doc.extracted(pages), name: Self.extractName(model.fileName, pages: targets))
    }

    func delete() {
        guard canDelete else { return }
        DigitalSigning.confirmChange(editor) { _delete(String(localized: "Delete")) }
    }

    private func _delete(_ name: String) {
        let pages = pages, removed = targets
        editor.perform(name) { doc.remove(pages) }
        model.noteRemoved(removed, count: doc.pageCount)
    }

    private func _import(_ source: Doc, at index: Int, name: String) {
        DigitalSigning.confirmChange(editor) {
            let count = doc.pageCount
            editor.perform(name) { doc.adopt(source, at: index) }
            model.noteInserted(index ..< index + doc.pageCount - count)
        }
    }

    static func extractName(_ name: String, pages selection: IndexSet) -> String {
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

    var body: some View {
        let tools = PageTools(model: model, editor: editor)
        Group {
            ToolButton(String(localized: "Insert Page"), symbol: "plus.rectangle.portrait") { tools.insert() }
            ToolButton(String(localized: "Append File"), symbol: "doc.badge.plus") { tools.append() }
            ToolButton(String(localized: "Rotate"), symbol: "arrow.clockwise") { tools.rotate(by: 90) }
                .disabled(!tools.canEdit)
            ToolButton(String(localized: "Copy"), symbol: "doc.on.doc") { tools.copy() }
                .disabled(!tools.canEdit)
            ToolButton(String(localized: "Paste"), symbol: "doc.on.clipboard") { tools.paste() }
                .disabled(!PageTools.canPaste)
            ToolButton(String(localized: "Extract"), symbol: "rectangle.portrait.and.arrow.right") { tools.extract() }
                .disabled(!tools.canEdit)
            ToolButton(String(localized: "Delete"), symbol: "trash", role: .destructive) { tools.delete() }
                .disabled(!tools.canDelete)
            ToolButton(String(localized: "Page Resize"), symbol: "arrow.up.left.and.arrow.down.right") {
                PageResize.present(editor, current: model.currentPage)
            }
            ToolMenu(String(localized: "Page Labels"), symbol: "tag") {
                tools.target.map { LabelCommand.nodes(at: $0, editor: editor) } ?? []
            }
            .disabled(!tools.canEdit)
        }
        .onReceive(NotificationCenter.default.publisher(for: activated)) { _ in
            model.objectWillChange.send()
        }
    }
}

#if os(macOS)
private let activated = NSApplication.didBecomeActiveNotification
#else
private let activated = UIApplication.didBecomeActiveNotification
#endif

extension Clipboard {
    func write(pages data: Data, image type: UTType) {
        var item: [(String, Any)] = [(UTType.pdf.identifier, data)]
        if let page = PageRaster.open(data), let image = PageRaster.render(page, dpi: 72, gray: false)?.data(as: type, lzw: type == .tiff) {
            item.append((type.identifier, image))
        }
        write([item])
    }
}
