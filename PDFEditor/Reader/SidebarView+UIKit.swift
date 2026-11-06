#if os(iOS)
import SwiftUI

extension View {
    func sidebarEditing(reset tab: SidebarTab) -> some View {
        modifier(_Editing(tab: tab))
    }

    func selectButton(shown: Bool) -> some View {
        modifier(_SelectButton(shown: shown))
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

private struct _SelectButton: ViewModifier {
    let shown: Bool
    @Environment(\.editMode) private var mode

    func body(content: Content) -> some View {
        HStack {
            content
            Spacer()
            if shown, let mode {
                let title: LocalizedStringKey = mode.wrappedValue.isEditing ? "Done" : "Select"
                Button(title) { withAnimation { mode.wrappedValue = mode.wrappedValue.isEditing ? .inactive : .active } }
            }
        }
    }
}
#endif
