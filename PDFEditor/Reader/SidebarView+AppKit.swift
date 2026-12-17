#if os(macOS)
import SwiftUI

extension View {
    func sidebarEditing(reset tab: SidebarTab) -> some View {
        self
    }

    func sidebarHeader<Picker: View>(title: String, selects: Bool, close: (() -> Void)?, @ViewBuilder picker: () -> Picker) -> some View {
        VStack(spacing: 0) {
            picker().pickerStyle(.menu).padding(8)
            self
        }
    }

    func rowMenu<Item: Hashable, Menu: View>(_ item: Item, in selection: Set<Item>, _ menu: @escaping (Set<Item>) -> Menu) -> some View {
        self
    }

    func selectionMenu<Item: Hashable, Menu: View>(_ type: Item.Type, _ menu: @escaping (Set<Item>) -> Menu) -> some View {
        contextMenu(forSelectionType: type, menu: menu)
    }

    func deleteCommand(_ action: (() -> Void)?) -> some View {
        onDeleteCommand(perform: action)
    }
}

extension IndexSet {
    func menuTargets(_ index: Int) -> IndexSet {
        [index]
    }
}
#endif
