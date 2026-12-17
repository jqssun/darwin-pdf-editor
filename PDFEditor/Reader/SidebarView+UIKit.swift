#if os(iOS)
import SwiftUI

extension View {
    func sidebarEditing(reset tab: SidebarTab) -> some View {
        modifier(_Editing(tab: tab))
    }

    func sidebarHeader<Picker: View>(title: String, selects: Bool, close: (() -> Void)?, @ViewBuilder picker: () -> Picker) -> some View {
        modifier(_Header(title: title, picker: picker(), selects: selects, close: close))
    }

    @ViewBuilder
    func rowMenu<Item: Hashable, Menu: View>(_ item: Item, in selection: Set<Item>, _ menu: @escaping (Set<Item>) -> Menu) -> some View {
        if #available(iOS 16, *) {
            self
        } else {
            contextMenu { menu(selection.contains(item) ? selection : [item]) }
        }
    }

    @ViewBuilder
    func selectionMenu<Item: Hashable, Menu: View>(_ type: Item.Type, _ menu: @escaping (Set<Item>) -> Menu) -> some View {
        if #available(iOS 16, *) {
            contextMenu(forSelectionType: type, menu: menu)
        } else {
            self
        }
    }

    func deleteCommand(_ action: (() -> Void)?) -> some View {
        self
    }
}

extension IndexSet {
    func menuTargets(_ index: Int) -> IndexSet {
        contains(index) ? self : [index]
    }
}

private struct _Editing: ViewModifier {
    let tab: SidebarTab
    @State private var mode = EditMode.inactive

    func body(content: Content) -> some View {
        content
            .environment(\.editMode, $mode)
            .onChange(of: tab) { _ in mode = .inactive }
    }
}

private struct _Header<Picker: View>: ViewModifier {
    let title: String
    let picker: Picker
    let selects: Bool
    let close: (() -> Void)?
    @Environment(\.editMode) private var mode

    func body(content: Content) -> some View {
        let editing = mode?.wrappedValue.isEditing == true
        let edit: LocalizedStringKey = editing ? "Done" : "Select"
        _menu(content)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    if selects, let mode {
                        Button(edit) { withAnimation { mode.wrappedValue = editing ? .inactive : .active } }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if let close, !editing { _CloseButton(action: close) }
                }
            }
    }

    @ViewBuilder
    private func _menu(_ content: Content) -> some View {
        if #available(iOS 16, *) {
            content.toolbarTitleMenu { picker.pickerStyle(.inline) }
        } else {
            content.toolbar { ToolbarItem(placement: .principal) { picker.pickerStyle(.menu) } }
        }
    }
}

private struct _CloseButton: View {
    let action: () -> Void

    var body: some View {
        if #available(iOS 26, *) {
            Button(role: .confirm, action: action)
        } else {
            Button("Done", action: action)
        }
    }
}
#endif
