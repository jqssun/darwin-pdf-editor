import AppKit
import Combine
import PDFKit
import SwiftUI

struct SearchPanel: View {
    @ObservedObject var model: ReaderModel
    @ObservedObject var search: DocumentSearch

    var body: some View {
        ScrollViewReader { proxy in
            List(selection: $search.current) {
                if search.hits.isEmpty {
                    if search.isSearching {
                        ProgressView()
                            .controlSize(.small)
                            .frame(maxWidth: .infinity)
                    } else if !model.searchMode.terms(model.query).isEmpty {
                        Text("No matches").foregroundStyle(.secondary)
                    }
                } else {
                    Section {
                        ForEach(Array(search.hits.enumerated()), id: \.offset) { _, hit in
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Page \(hit.page + 1)")
                                Text(hit.snippet)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                        }
                    } header: {
                        Text("\(search.hits.count) matches")
                    }
                }
            }
            .listStyle(.sidebar)
            .onChange(of: search.current) { if let index = $1 { proxy.scrollTo(index) } }
        }
    }
}

struct FindCommands: Commands {
    @FocusedObject private var model: ReaderModel?

    var body: some Commands {
        CommandGroup(after: .textEditing) {
            Menu("Find") {
                Button("Find…") { model?.find() }
                    .keyboardShortcut("f")
                Button("Find Next") { model?.findNext() }
                    .keyboardShortcut("g")
                Button("Find Previous") { model?.findPrevious() }
                    .keyboardShortcut("g", modifiers: [.command, .shift])
                Button("Use Selection for Find") { model?.useSelectionForFind() }
                    .keyboardShortcut("e")
                Button("Jump to Selection") { model?.jumpToSelection() }
                    .keyboardShortcut("j")
            }
            .disabled(model == nil)
        }
    }
}

struct SearchMenu: NSViewRepresentable {
    @ObservedObject var model: ReaderModel

    func makeNSView(context: Context) -> SearchMenuView {
        SearchMenuView(model: model)
    }

    func updateNSView(_ view: SearchMenuView, context: Context) {
        view.refresh()
    }
}

final class SearchMenuView: NSView {
    private let model: ReaderModel
    private weak var item: NSSearchToolbarItem?
    private var mode: SearchMode?
    private var changes: Set<AnyCancellable> = []

    init(model: ReaderModel) {
        self.model = model
        super.init(frame: .zero)
        NotificationCenter.default.publisher(for: NSToolbar.willAddItemNotification)
            .filter { [weak self] in $0.object as? NSToolbar === self?.window?.toolbar }
            .compactMap { $0.userInfo?["item"] as? NSSearchToolbarItem }
            .sink { [weak self] in self?._adopt($0) }
            .store(in: &changes)
        model.findRequested
            .sink { [weak self] in self?.item?.beginSearchInteraction() }
            .store(in: &changes)
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        refresh()
    }

    func refresh() {
        if let found = window?.toolbar?.items.lazy.compactMap({ $0 as? NSSearchToolbarItem }).first { _adopt(found) }
    }

    private func _adopt(_ found: NSSearchToolbarItem) {
        guard found !== item || mode != model.searchMode else { return }
        item = found
        mode = model.searchMode
        let menu = NSMenu()
        for (tag, mode) in SearchMode.allCases.enumerated() {
            let entry = NSMenuItem(title: mode.title, action: #selector(_pick(_:)), keyEquivalent: "")
            entry.target = self
            entry.tag = tag
            entry.state = mode == self.mode ? .on : .off
            menu.addItem(entry)
        }
        found.searchField.searchMenuTemplate = menu
    }

    @objc private func _pick(_ sender: NSMenuItem) {
        model.searchMode = SearchMode.allCases[sender.tag]
    }
}
