#if os(iOS)
import UIKit

final class ListPicker: KeyView, UITableViewDataSource, UITableViewDelegate, Zoomable {
    var onChange: ((Int) -> Void)?
    let table = UITableView(frame: .zero, style: .plain)
    private let options: [String]
    private let height: CGFloat
    private var zoom: CGFloat = 1

    init(options: [String], row: Int, height: CGFloat) {
        self.options = options
        self.height = height
        super.init(frame: .zero)
        table.rowHeight = height
        table.estimatedRowHeight = height
        table.separatorStyle = .none
        table.sectionHeaderTopPadding = 0
        table.contentInsetAdjustmentBehavior = .never
        table.backgroundColor = .systemBackground
        table.allowsMultipleSelection = false
        table.showsVerticalScrollIndicator = true
        table.dataSource = self
        table.reloadData()
        if options.indices.contains(row) {
            table.selectRow(at: IndexPath(row: row, section: 0), animated: false, scrollPosition: .none)
        }
        table.delegate = self
        fill(table)
        layer.borderWidth = 1
        _border()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    var responder: PlatformView {
        self
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        _border()
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        options.count
    }

    func zoom(from old: CGFloat, to new: CGFloat) {
        let row = table.indexPathForSelectedRow
        let top = table.contentOffset.y * new / old
        zoom = new
        table.rowHeight = height * new
        table.estimatedRowHeight = table.rowHeight
        table.reloadData()
        table.selectRow(at: row, animated: false, scrollPosition: .none)
        table.layoutIfNeeded()
        _scroll(to: top)
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "ChoiceColumnIdentifier")
            ?? UITableViewCell(style: .default, reuseIdentifier: "ChoiceColumnIdentifier")
        let text = options[indexPath.row]
        let zoom = zoom
        cell.configurationUpdateHandler = { cell, state in
            var content = UIListContentConfiguration.cell()
            content.text = text
            content.textProperties.font = .systemFont(ofSize: 13 * zoom)
            content.textProperties.numberOfLines = 1
            content.textProperties.color = state.isSelected ? .white : .label
            content.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: 2 * zoom, bottom: 0, trailing: 2 * zoom)
            cell.contentConfiguration = content
            var background = UIBackgroundConfiguration.listPlainCell()
            background.backgroundColor = state.isSelected ? .tintColor : .clear
            cell.backgroundConfiguration = background
        }
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        onChange?(indexPath.row)
    }

    override func claim(_ key: KeyCommand) -> Bool {
        if super.claim(key) { return true }
        switch key {
        case .move(.up, _): _select(-1)
        case .move(.down, _): _select(1)
        case .home: _scroll(to: -.greatestFiniteMagnitude)
        case .end: _scroll(to: .greatestFiniteMagnitude)
        case .pageUp: _scroll(to: table.contentOffset.y - table.bounds.height)
        case .pageDown: _scroll(to: table.contentOffset.y + table.bounds.height)
        default: return false
        }
        return true
    }

    private func _select(_ delta: Int) {
        guard !options.isEmpty else { return }
        let current = table.indexPathForSelectedRow?.row
        let next = current.map { min(max($0 + delta, 0), options.count - 1) } ?? (delta > 0 ? 0 : options.count - 1)
        guard next != current else { return }
        let path = IndexPath(row: next, section: 0)
        table.selectRow(at: path, animated: false, scrollPosition: .none)
        table.scrollToRow(at: path, at: .none, animated: false)
        onChange?(next)
    }

    private func _scroll(to y: CGFloat) {
        let bottom = max(0, table.contentSize.height - table.bounds.height)
        table.setContentOffset(CGPoint(x: 0, y: min(max(y, 0), bottom)), animated: false)
    }

    private func _border() {
        layer.borderColor = UIColor.opaqueSeparator.resolvedColor(with: traitCollection).cgColor
    }
}
#endif
