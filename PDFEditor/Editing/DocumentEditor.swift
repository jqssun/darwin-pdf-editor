import AppKit
import Combine
import PDFKit

/// per mode state owned by editor
@MainActor
protocol EditorSession: AnyObject {
    associatedtype Tool: CaseIterable & Equatable
    static var mode: EditorMode { get }
    var editor: DocumentEditor { get }
    var tool: Tool? { get }
    init(editor: DocumentEditor)
    func page(_ tool: Tool) -> PageTool?
    func select(_ tool: Tool)
}

extension EditorSession {
    var tool: Tool? {
        Tool.allCases.first { page($0) === editor.tool }
    }

    func select(_ tool: Tool) {
        if let page = page(tool) { editor.use(page, in: Self.mode) }
    }

    /// clicking selected tool goes back to pointer
    func toggle(_ tool: Tool) {
        if self.tool == tool {
            editor.use(editor.pointer)
        } else {
            select(tool)
        }
    }
}

@MainActor
final class DocumentEditor: ObservableObject {
    let document: PDFDocument
    let undoManager: UndoManager
    let pageChanged = PassthroughSubject<Int, Never>()
    let contentChanged = PassthroughSubject<Void, Never>()
    let navigation = PassthroughSubject<Int, Never>()
    let selectTool = TextSelectTool()
    let pointer: PointerTool
    let formFiller: FormFiller
    weak var host: PageHosting?
    @Published private(set) var tool: PageTool
    @Published private(set) var mode: EditorMode?
    private var sessions: [ObjectIdentifier: any EditorSession] = [:]

    init(document: PDFDocument, undoManager: UndoManager) {
        self.document = document
        self.undoManager = undoManager
        document.delegate = AnnotationClasses.shared
        document.loadRichText()
        pointer = PointerTool(text: selectTool)
        tool = pointer
        formFiller = FormFiller(document: document)
    }

    func session<S: EditorSession>(_ type: S.Type) -> S {
        if let found = sessions[ObjectIdentifier(type)] as? S { return found }
        let made = S(editor: self)
        sessions[ObjectIdentifier(type)] = made
        return made
    }

    func choose(_ next: EditorMode?) {
        mode = next
        use(pointer)
    }

    /// enters mode first
    func use(_ next: PageTool, in mode: EditorMode) {
        if self.mode != mode { choose(mode) }
        use(next)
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

    @discardableResult
    func replacePages(_ swaps: [(old: PDFPage, data: [Data])], name: String, then: ([[PDFPage]]) -> Void = { _ in }) -> [[PDFPage]]? {
        let sources = swaps.map { $0.data.compactMap(PDFDocument.init(data:)) }
        let pages = sources.map { $0.compactMap { $0.page(at: 0) } }
        guard document.allowsDocumentAssembly, zip(swaps, pages).allSatisfy({ $0.data.count == $1.count }) else {
            NSSound.beep()
            return nil
        }
        let changes = zip(swaps, pages).filter { !$1.isEmpty && $0.old.document === document }.map { (old: $0.old, new: $1) }
        for change in changes {
            change.new.forEach { $0.rotation = change.old.rotation }
        }
        guard let first = changes.first else { return pages }
        withExtendedLifetime(sources) {
            group(name) {
                perform(name, on: document.index(for: first.old), change: { $0._swap(changes) }, revert: { $0._unswap(changes) })
                then(pages)
            }
        }
        return pages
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

    /// one undo step swapping annotations on page
    func replace(_ old: [PDFAnnotation], with new: [PDFAnnotation], on page: PDFPage, name: String) {
        let detach = { (annotation: PDFAnnotation) in
            annotation.popup.map(page.removeAnnotation)
            page.removeAnnotation(annotation)
        }
        perform(name, on: document.index(for: page), change: { _ in
            old.forEach(detach)
            new.forEach(page.addAnnotation)
        }, revert: { _ in
            new.reversed().forEach(detach)
            old.forEach(page.addAnnotation)
        })
    }

    func add(_ new: [PDFAnnotation], to page: PDFPage, name: String) {
        replace([], with: new, on: page, name: name)
    }

    func remove(_ old: [PDFAnnotation], from page: PDFPage, name: String) {
        replace(old, with: [], on: page, name: name)
    }

    func reshape(
        _ annotations: [PDFAnnotation],
        on index: Int,
        name: String,
        from before: [AnnotationShape]? = nil,
        _ change: () -> Void = {}
    ) {
        let before = before ?? annotations.map(AnnotationShape.init)
        change()
        let after = annotations.map(AnnotationShape.init)
        perform(
            name,
            on: index,
            change: { _ in zip(annotations, after).forEach { $1.restore($0) } },
            revert: { _ in zip(annotations, before).forEach { $1.restore($0) } }
        )
    }

    /// several changes as one undo step
    func group(_ name: String, _ body: () -> Void) {
        undoManager.beginUndoGrouping()
        body()
        undoManager.setActionName(name)
        undoManager.endUndoGrouping()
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
        objectWillChange.send()
        pageChanged.send(page)
    }
}
