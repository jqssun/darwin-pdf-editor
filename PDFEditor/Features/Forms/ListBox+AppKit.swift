#if os(macOS)
import AppKit

final class ListPicker: NSScrollView, NSTableViewDataSource, NSTableViewDelegate {
    var onChange: ((Int) -> Void)?
    var onCommand: ((KeyCommand) -> Bool)? {
        get { table.onCommand }
        set { table.onCommand = newValue }
    }

    let table = KeyTable()
    private let options: [String]

    var responder: NSView {
        table
    }

    init(options: [String], row: Int, height: CGFloat) {
        self.options = options
        super.init(frame: .zero)
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("ChoiceColumnIdentifier"))
        column.width = 100
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .plain
        table.focusRingType = .none
        table.intercellSpacing = NSSize(width: 17, height: 0)
        table.rowHeight = height
        table.backgroundColor = .controlBackgroundColor
        table.allowsMultipleSelection = false
        table.allowsEmptySelection = true
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.dataSource = self
        if options.indices.contains(row) { table.selectRowIndexes([row], byExtendingSelection: false) }
        table.delegate = self
        documentView = table
        borderType = .lineBorder
        hasVerticalScroller = true
        autohidesScrollers = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        options.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = NSTableCellView()
        let label = NSTextField(labelWithString: options[row])
        label.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(label)
        cell.textField = label
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: -6),
            label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: 6),
            label.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        if table.selectedRow >= 0 { onChange?(table.selectedRow) }
    }
}

final class KeyTable: NSTableView {
    var onCommand: ((KeyCommand) -> Bool)?

    override func keyDown(with event: NSEvent) {
        if let onCommand, KeyBindings.claim(event, command: onCommand) { return }
        super.keyDown(with: event)
    }
}
#endif
