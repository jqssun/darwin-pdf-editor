import SwiftUI

struct Dialog<Content: View, Side: View, Bar: View> {
    let title: String?
    let buttons: DialogButtons
    let busy: Bool
    let status: LocalizedStringKey?
    let width: CGFloat?
    let spacing: CGFloat
    let alignment: HorizontalAlignment
    let content: Content
    let side: Side
    let bar: Bar

    init(
        _ title: String?,
        confirm: LocalizedStringKey,
        enabled: Bool = true,
        busy: Bool = false,
        status: LocalizedStringKey? = nil,
        width: CGFloat? = nil,
        spacing: CGFloat = 12,
        alignment: HorizontalAlignment = .leading,
        onCancel: @escaping () -> Void,
        onConfirm: @escaping () -> Void,
        @ViewBuilder content: () -> Content,
        @ViewBuilder side: () -> Side = { EmptyView() },
        @ViewBuilder bar: (DialogButtons) -> Bar = { _ in EmptyView() }
    ) {
        self.title = title
        buttons = DialogButtons(title: confirm, enabled: enabled, onCancel: onCancel, onConfirm: onConfirm)
        self.busy = busy || status != nil
        self.status = status
        self.width = width
        self.spacing = spacing
        self.alignment = alignment
        self.content = content()
        self.side = side()
        self.bar = bar(buttons)
    }

    var hasSide: Bool {
        Side.self != EmptyView.self
    }

    var hasBar: Bool {
        Bar.self != EmptyView.self
    }
}

struct DialogButtons {
    let title: LocalizedStringKey
    let enabled: Bool
    let onCancel: () -> Void
    let onConfirm: () -> Void
}

struct DialogGroup<Content: View> {
    enum Style {
        case box
        case form
        case panel
    }

    let title: LocalizedStringKey
    let style: Style
    let content: Content

    init(_ title: LocalizedStringKey, style: Style = .box, @ViewBuilder content: () -> Content) {
        self.title = title
        self.style = style
        self.content = content()
    }
}
