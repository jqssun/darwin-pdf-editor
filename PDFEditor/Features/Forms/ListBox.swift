import AppKit
import PDFKit

final class ListPicker: NSScrollView, NSTableViewDataSource, NSTableViewDelegate {
    var onChange: (([Int]) -> Void)?
    var onCommand: ((Selector) -> Bool)? {
        get { table.onCommand }
        set { table.onCommand = newValue }
    }

    let table = KeyTable()
    private let options: [String]

    init(options: [String], selection: [Int], multiple: Bool) {
        self.options = options
        super.init(frame: .zero)
        let column = NSTableColumn()
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .plain
        table.intercellSpacing = .zero
        table.allowsMultipleSelection = multiple
        table.allowsEmptySelection = true
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.dataSource = self
        table.selectRowIndexes(IndexSet(selection.filter(options.indices.contains)), byExtendingSelection: false)
        table.delegate = self
        documentView = table
        hasVerticalScroller = true
        autohidesScrollers = true
        drawsBackground = true
        backgroundColor = .textBackgroundColor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        options.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let label = NSTextField(labelWithString: options[row])
        label.font = tableView.font
        label.lineBreakMode = .byTruncatingTail
        return label
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        onChange?(Array(table.selectedRowIndexes))
    }
}

final class KeyTable: NSTableView {
    var onCommand: ((Selector) -> Bool)?

    override var font: NSFont? {
        didSet {
            guard let font else { return }
            rowHeight = ceil(font.ascender - font.descender + font.leading) + 2
            reloadData()
        }
    }

    /// table keyDown skips key bindings so they run here first
    override func keyDown(with event: NSEvent) {
        if let onCommand, KeyBindings.claim(event, command: onCommand) { return }
        super.keyDown(with: event)
    }
}
