import SwiftUI

extension DocumentEditor {
    func editOutline(_ name: String, _ change: (inout OutlineTree) throws -> Void) rethrows {
        guard doc.canBookmark else { return }
        try perform(name) {
            var tree = OutlineTree(store)
            try change(&tree)
            tree.save()
        }
    }
}

struct OutlineList: View {
    @ObservedObject var model: ReaderModel
    @ObservedObject var editor: DocumentEditor
    let opened: () -> Void
    @State private var picked: Set<Int> = []
    @State private var shown: [Int: Bool] = [:]
    @State private var renaming: Int?
    @Environment(\.listEditing) private var editing

    var body: some View {
        let items = Outline.items(in: editor.doc)
        let rows = _rows(items, depth: 0)
        let found = Dictionary(items.flatMap(\.flattened).map { ($0.id, $0) }) { first, _ in first }
        let allowed = editor.doc.canBookmark
        let menu = { (ids: Set<Int>) in MenuNodes(nodes: _menu(ids, found: found, allowed: allowed)) }
        let selection = _selection(rows)
        ScrollViewReader { proxy in
            List(selection: selection) {
                ForEach(rows) { row in
                    _OutlineRow(row: row, renaming: renaming == row.id) { shown[row.id] = !row.open } rename: { _rename(row.id, $0) }
                        .tapSelects { selection.wrappedValue = [row.id] }
                        .rowMenu(row.id, in: picked, menu)
                        .swipeActions {
                            Button(role: .destructive) { _delete([row.id]) } label: { Label("Delete", systemImage: "trash.fill") }
                                .disabled(!allowed)
                        }
                }
                .onMove(perform: allowed ? { _drop(rows, from: $0, to: $1) } : nil)
            }
            .listStyle(.sidebar)
            .selectionMenu(Int.self, menu)
            .deleteCommand(picked.isEmpty || !allowed ? nil : { _delete(picked) })
            .safeAreaInset(edge: .bottom, spacing: 0) { _bar(allowed, found: found) }
            .onChange(of: renaming) { if let id = $0 { proxy.scrollTo(id) } }
        }
        .onChange(of: ObjectIdentifier(editor)) { _ in
            picked = []
            shown = [:]
            renaming = nil
        }
    }

    private func _rows(_ items: [Outline], depth: Int) -> [_Row] {
        items.flatMap { item in
            let open = shown[item.id] ?? item.open
            return [_Row(item: item, depth: depth, open: open)] + (open ? _rows(item.children, depth: depth + 1) : [])
        }
    }

    private func _selection(_ rows: [_Row]) -> Binding<Set<Int>> {
        Binding { picked } set: { next in
            let added = rows.first { next.contains($0.id) && !picked.contains($0.id) }
            if let page = added?.item.page(in: editor.doc) {
                model.go(to: page)
                if !editing { opened() }
            }
            picked = next
        }
    }

    private func _bar(_ allowed: Bool, found: [Int: Outline]) -> some View {
        let roots = OutlineTree(editor.store).roots(picked)
        return VStack(spacing: 0) {
            Divider()
            HStack {
                Menu {
                    MenuNodes(nodes: _adds(picked, allowed: allowed))
                } label: {
                    Label("Add Item", systemImage: "plus")
                } primaryAction: {
                    _add(child: false, near: picked)
                }
                .labelStyle(.iconOnly)
                .menuStyle(.borderlessButton)
                .fixedSize()
                .disabled(!allowed)
                Spacer()
                if !roots.isEmpty {
                    ColorWell(color: _color(roots, items: roots.compactMap { found[$0] }))
                        .disabled(!allowed)
                        .help(Text("Color"))
                        .accessibilityLabel(Text("Color"))
                }
            }
            .padding(8)
        }
        .background(.bar)
    }

    private func _adds(_ ids: Set<Int>, allowed: Bool) -> [MenuNode] {
        [
            .action(String(localized: "Add Item"), enabled: allowed) { _add(child: false, near: ids) },
            .action(String(localized: "Add Child"), enabled: allowed && !ids.isEmpty) { _add(child: true, near: ids) }
        ]
    }

    private func _menu(_ ids: Set<Int>, found: [Int: Outline], allowed: Bool) -> [MenuNode] {
        let tree = OutlineTree(editor.store)
        let roots = tree.roots(ids)
        guard !roots.isEmpty else { return Array(_adds(ids, allowed: allowed).prefix(1)) }
        let move = { (title: String, can: Bool, change: @escaping (inout OutlineTree) -> Void) in
            MenuNode.action(title, enabled: allowed && can) { _move(title, roots, change) }
        }
        return _adds(ids, allowed: allowed) + [
            .divider,
            .action(String(localized: "Rename"), enabled: allowed && roots.count == 1) { renaming = roots.first },
            .action(String(localized: "Set to Current Page"), enabled: allowed) {
                if let here = _here { editor.editOutline(String(localized: "Set to Current Page")) { $0.point(roots, to: OutlineTree.dest(here)) } }
            },
            .submenu(String(localized: "Style"), enabled: allowed, _styles(roots, items: roots.compactMap { found[$0] })),
            .divider,
            move(String(localized: "Move Up"), tree.canShift(ids, down: false)) { $0.shift(roots, down: false) },
            move(String(localized: "Move Down"), tree.canShift(ids, down: true)) { $0.shift(roots, down: true) },
            move(String(localized: "Indent"), tree.canShift(ids, down: false)) { $0.indent(roots) },
            move(String(localized: "Outdent"), tree.canOutdent(ids)) { $0.outdent(roots) },
            .divider,
            .action(String(localized: "Delete"), enabled: allowed) { _delete(ids) }
        ]
    }

    private func _styles(_ roots: [Int], items: [Outline]) -> [MenuNode] {
        let name = String(localized: "Change Style")
        return [(String(localized: "Bold"), Outline.Flags.bold), (String(localized: "Italic"), .italic)].map { title, flag in
            let on = items.allSatisfy { $0.flags.contains(flag) }
            return MenuNode.action(title, checked: on) { editor.editOutline(name) { $0.flag(roots, flag, on: !on) } }
        }
    }

    private func _color(_ roots: [Int], items: [Outline]) -> Binding<RGBA> {
        Binding { items.first?.color ?? .black } set: { next in
            editor.editOutline(String(localized: "Change Style")) { $0.color(roots, next) }
        }
    }

    private var _here: PDFValue? {
        let page = model.currentPage
        guard editor.doc.page(at: page) != nil else { return nil }
        let spot = editor.host?.topLeft
        return editor.doc.destination(page: page, point: spot?.index == page ? spot?.point : nil)
    }

    private func _add(child: Bool, near ids: Set<Int>) {
        let page = model.currentPage
        guard let here = _here else { return }
        let tree = OutlineTree(editor.store)
        let anchor = tree.roots(ids).last
        let parent = child ? anchor ?? OutlineTree.top : anchor.flatMap(tree.parent(of:)) ?? OutlineTree.top
        let after = child || anchor == nil ? tree.kids(of: parent).last : anchor
        let title = String(localized: "Page \(editor.doc.label(at: page) ?? String(page + 1))")
        var added: Int?
        editor.editOutline(child ? String(localized: "Add Child") : String(localized: "Add Item")) {
            added = $0.add(title, target: OutlineTree.dest(here), into: parent, after: after)
        }
        guard let added else { return }
        shown[parent] = true
        picked = [added]
        renaming = added
    }

    private func _rename(_ num: Int, _ title: String?) {
        guard renaming == num else { return }
        renaming = nil
        guard let title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        editor.editOutline(String(localized: "Rename")) { $0.rename(num, to: title) }
    }

    private func _delete(_ ids: Set<Int>) {
        editor.editOutline(String(localized: "Delete")) { $0.remove(Array(ids)) }
        picked = []
    }

    private func _move(_ name: String, _ roots: [Int], _ change: (inout OutlineTree) -> Void) {
        editor.editOutline(name, change)
        let tree = OutlineTree(editor.store)
        for num in roots {
            if let parent = tree.parent(of: num) { shown[parent] = true }
        }
    }

    private func _drop(_ rows: [_Row], from source: IndexSet, to destination: Int) {
        let tree = OutlineTree(editor.store)
        let moving = tree.roots(Set(source.map { rows[$0].id }))
        guard let first = moving.first else { return }
        let gone = Set(moving)
        var kept: [(index: Int, row: _Row)] = []
        var skipped: Int?
        for (index, row) in rows.enumerated() {
            if let depth = skipped, row.depth > depth { continue }
            skipped = gone.contains(row.id) ? row.depth : nil
            if skipped == nil { kept.append((index, row)) }
        }
        let slot = kept.filter { $0.index < destination }.count
        let name = String(localized: "Move")
        guard slot > 0 else { return _move(name, moving) { $0.move(moving, into: OutlineTree.top, after: nil) } }
        let above = kept[slot - 1].row
        let low = slot < kept.count ? kept[slot].row.depth : 0
        let high = above.open && !above.item.children.isEmpty ? above.depth + 1 : above.depth
        let depth = min(max(tree.depth(of: first), low), high)
        guard depth <= above.depth else { return _move(name, moving) { $0.move(moving, into: above.id, after: nil) } }
        var sibling = above.id
        for _ in depth ..< above.depth {
            sibling = tree.parent(of: sibling) ?? sibling
        }
        let parent = tree.parent(of: sibling) ?? OutlineTree.top
        _move(name, moving) { $0.move(moving, into: parent, after: sibling) }
    }
}

private struct _Row: Identifiable {
    let item: Outline
    let depth: Int
    let open: Bool

    var id: Int {
        item.id
    }
}

private struct _OutlineRow: View {
    let row: _Row
    let renaming: Bool
    let toggle: () -> Void
    let rename: (String?) -> Void

    var body: some View {
        let leaf = row.item.children.isEmpty
        HStack(spacing: 4) {
            Button(action: toggle) {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(row.open ? 90 : 0))
                    .frame(width: 14)
            }
            .buttonStyle(.borderless)
            .opacity(leaf ? 0 : 1)
            .disabled(leaf)
            .accessibilityHidden(leaf)
            .accessibilityLabel(row.open ? Text("Collapse") : Text("Expand"))
            if renaming {
                _TitleField(title: row.item.title, done: rename)
            } else {
                _title
            }
        }
        .padding(.leading, CGFloat(row.depth) * 12)
    }

    private var _title: some View {
        let item = row.item
        let text = Text(item.title).fontWeight(item.flags.contains(.bold) ? .bold : nil)
        return (item.flags.contains(.italic) ? text.italic() : text)
            .foregroundColor(item.color.flatMap { $0.near(.black) ? nil : Color(cgColor: $0.cg) })
            .lineLimit(2)
    }
}

private struct _TitleField: View {
    let done: (String?) -> Void
    @State private var draft: String
    @FocusState private var focused: Bool

    init(title: String, done: @escaping (String?) -> Void) {
        self.done = done
        _draft = State(initialValue: title)
    }

    var body: some View {
        TextField("Title", text: $draft)
            .focused($focused)
            .onSubmit { done(draft) }
            .onChange(of: focused) { if !$0 { done(draft) } }
            .task { focused = true }
        #if os(macOS)
            .onExitCommand { done(nil) }
        #else
            .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)) { note in
                DispatchQueue.main.async { (note.object as? UITextField)?.selectAll(nil) }
            }
        #endif
    }
}
