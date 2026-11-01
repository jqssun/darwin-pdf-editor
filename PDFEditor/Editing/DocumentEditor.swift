import AppKit
import Combine
import PDFKit

@MainActor
final class DocumentEditor: ObservableObject {
    let document: PDFDocument
    let undoManager: UndoManager
    let pageChanged = PassthroughSubject<Int, Never>()
    let contentChanged = PassthroughSubject<Void, Never>()
    let navigation = PassthroughSubject<Int, Never>()
    let selectTool = TextSelectTool()
    let pointer: PointerTool
    var formFiller: FormFilling?
    weak var host: PageHosting?
    @Published private(set) var tool: PageTool
    @Published private(set) var mode: EditorMode?
    @Published private(set) var revision = 0

    init(document: PDFDocument, undoManager: UndoManager) {
        self.document = document
        self.undoManager = undoManager
        document.delegate = AnnotationClasses.shared
        document.loadRichText()
        pointer = PointerTool(text: selectTool)
        tool = pointer
        formFiller = FormFiller(document: document)
    }

    func choose(_ next: EditorMode?) {
        mode = next
        use(pointer)
    }

    func use(_ next: PageTool) {
        guard next !== tool else { return }
        tool.deactivate(editor: self)
        tool = next
    }

    func follow(_ link: PDFAnnotation) {
        switch link.action {
        case let action as PDFActionGoTo:
            if let page = action.destination.page {
                navigation.send(document.index(for: page))
            }
        case let action as PDFActionURL:
            if let url = action.url {
                NSWorkspace.shared.open(url)
            }
        default:
            if let page = link.destination?.page {
                navigation.send(document.index(for: page))
            }
        }
    }

    func replacePage(at index: Int, with page: PDFPage, name: String) {
        guard let old = document.page(at: index) else { return }
        replacePages([(old, [page])], name: name)
    }

    func replacePages(_ swaps: [(old: PDFPage, new: [PDFPage])], name: String) {
        let swaps = swaps.filter { !$0.new.isEmpty && $0.old.document === document }
        guard let first = swaps.first else { return }
        perform(name, on: document.index(for: first.old), change: { $0._swap(swaps) }, revert: { $0._unswap(swaps) })
    }

    private func _swap(_ swaps: [(old: PDFPage, new: [PDFPage])]) {
        for (old, new) in swaps {
            let index = document.index(for: old)
            for annotation in old.annotations {
                let center = CGPoint(x: annotation.bounds.midX, y: annotation.bounds.midY)
                old.removeAnnotation(annotation)
                (new.first { $0.bounds(for: .cropBox).contains(center) } ?? new[0]).addAnnotation(annotation)
            }
            document.removePage(at: index)
            for (offset, page) in new.enumerated() {
                document.insert(page, at: index + offset)
            }
        }
        contentChanged.send()
    }

    private func _unswap(_ swaps: [(old: PDFPage, new: [PDFPage])]) {
        for (old, new) in swaps.reversed() {
            let index = document.index(for: new[0])
            for page in new {
                for annotation in page.annotations {
                    page.removeAnnotation(annotation)
                    old.addAnnotation(annotation)
                }
                document.removePage(at: index)
            }
            document.insert(old, at: index)
        }
        contentChanged.send()
    }

    func redraw(page: Int) {
        pageChanged.send(page)
    }

    func perform(_ name: String, on page: Int, change: @escaping (DocumentEditor) -> Void, revert: @escaping (DocumentEditor) -> Void) {
        change(self)
        let grouped = !undoManager.isUndoing && !undoManager.isRedoing
        if grouped { undoManager.beginUndoGrouping() }
        undoManager.registerUndo(withTarget: self) { editor in
            editor.perform(name, on: page, change: revert, revert: change)
        }
        undoManager.setActionName(name)
        if grouped { undoManager.endUndoGrouping() }
        revision += 1
        pageChanged.send(page)
    }
}
