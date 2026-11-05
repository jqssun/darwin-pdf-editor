import Combine
import CoreGraphics
#if os(macOS)
import AppKit
#else
import UIKit
#endif

@MainActor
final class ContactGrid: NSObject {
    let grid = SheetView()
    let feed = ThumbnailFeed()
    private(set) var model: ReaderModel?
    private var generation: Int?
    private var labels: [String]?
    private var ready: AnyCancellable?
    #if os(macOS)
    let scroll = NSScrollView()
    #else
    var scroll: UIView {
        grid
    }
    #endif

    override init() {
        super.init()
        _setUp()
        grid.onOpen = { [weak self] in self?.model?.openPage($0) }
        grid.tools = { [weak self] in self?.model?.pageTools }
        grid.pageMenu = { [weak self] in self?._nodes($0) }
        grid.onWindow = { [weak self] in self?._appear() }
        ready = feed.delivered.sink { [weak self] in self?._refresh($0) }
    }

    func sync(_ model: ReaderModel) {
        self.model = model
        if generation != model.documentGeneration {
            generation = model.documentGeneration
            labels = model.editor?.doc.labels
            _attach()
            grid.reloadData()
        }
        grid.select(Set(model.selection.map { IndexPath(item: $0, section: 0) }))
    }

    var count: Int {
        model?.pageCount ?? 0
    }

    func label(_ index: Int) -> String {
        labels?[index] ?? (index + 1).formatted()
    }

    func aspect(_ index: Int) -> CGSize? {
        model.map { ThumbnailFeed.size(index, in: $0) }
    }

    func picked(_ added: [Int]) {
        note()
        if let index = added.min() { model?.noteVisiblePage(index) }
    }

    func note() {
        model?.selection = IndexSet(grid.picked.map(\.item))
    }

    private func _attach() {
        guard let model, grid.window != nil else { return }
        feed.attach(model, scale: grid.backingScale)
    }

    private func _appear() {
        _attach()
        grid.takeFocus()
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?._reveal() }
        }
    }

    private func _reveal() {
        guard let model, model.currentPage < grid.numberOfItems(inSection: 0) else { return }
        grid.reveal(IndexPath(item: model.currentPage, section: 0))
    }

    private func _refresh(_ index: Int) {
        grid.tile(at: index)?.thumbnail = feed.image(index)
    }

    private func _nodes(_ index: Int) -> [MenuNode]? {
        guard let model, let editor = model.editor else { return nil }
        let page = model.selection.contains(index) ? model.selection.first ?? index : index
        return LabelCommand.nodes(at: page, editor: editor)
    }
}

enum SheetLayout {
    static let item = CGSize(width: 180, height: 236)
    static let spacing: CGFloat = 8
    static let inset = PlatformEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)

    static func fit(_ aspect: CGSize, in box: CGRect) -> CGRect {
        let fit = min(box.width / max(aspect.width, 1), box.height / max(aspect.height, 1))
        let size = CGSize(width: (aspect.width * fit).rounded(), height: (aspect.height * fit).rounded())
        let origin = CGPoint(x: (box.midX - size.width / 2).rounded(), y: (box.midY - size.height / 2).rounded())
        return CGRect(origin: origin, size: size)
    }

    static func frames(in bounds: CGRect, caption: CGFloat, aspect: CGSize, flipped: Bool) -> (label: CGRect, page: CGRect) {
        let label = CGRect(x: 8, y: flipped ? bounds.height - 8 - caption : 8, width: bounds.width - 16, height: caption)
        let box = CGRect(x: 8, y: flipped ? 8 : 8 + caption + 4, width: bounds.width - 16, height: bounds.height - 20 - caption)
        return (label, fit(aspect, in: box))
    }
}

extension SheetView {
    #if os(macOS)
    @objc func copy(_ sender: Any?) {
        tools?()?.copy()
    }

    @objc func cut(_ sender: Any?) {
        tools?()?.cut()
    }

    @objc func paste(_ sender: Any?) {
        tools?()?.paste()
    }

    @objc func delete(_ sender: Any?) {
        tools?()?.delete()
    }
    #else
    override func copy(_ sender: Any?) {
        tools?()?.copy()
    }

    override func cut(_ sender: Any?) {
        tools?()?.cut()
    }

    override func paste(_ sender: Any?) {
        tools?()?.paste()
    }

    override func delete(_ sender: Any?) {
        tools?()?.delete()
    }
    #endif

    func allows(_ action: Selector?) -> Bool {
        guard let tools = tools?() else { return false }
        switch action {
        case #selector(copy(_:)): return tools.canEdit
        case #selector(cut(_:)), #selector(delete(_:)): return tools.canDelete
        case #selector(paste(_:)): return PageTools.canPaste
        case #selector(selectAll(_:)): return numberOfItems(inSection: 0) > 0
        default: return true
        }
    }
}
