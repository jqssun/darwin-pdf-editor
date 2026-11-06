import Foundation

extension ViewCommands {
    static var physicalSize: MenuNode {
        .command(String(localized: "Physical Size"), #selector(ReaderController.zoomToPhysicalSize(_:)))
    }

    static var zoomToSelection: MenuNode {
        .command(String(localized: "Zoom to Selection"), #selector(ReaderController.zoomToSelection(_:)), key: "*")
    }

    static var magnifier: MenuNode {
        .command(String(localized: "Show Magnifier"), #selector(ReaderController.toggleMagnifier(_:)), key: MenuKey("`", []))
    }

    static var theme: MenuNode {
        .submenu(String(localized: "Theme"), Theme.menuOrder.map {
            .command($0.title, #selector(ReaderController.theme(_:)), tag: $0.rawValue)
        })
    }

    static var tools: [MenuNode] {
        [
            magnifier,
            .divider,
            .command(String(localized: "Rectangular Selection"), #selector(ReaderController.rectangularSelection(_:))),
            .command(String(localized: "Text Selection"), #selector(ReaderController.textSelection(_:))),
            .command(String(localized: "Crop"), #selector(ReaderController.cropToSelection(_:)), key: "k"),
            .divider
        ]
    }

    static var popupExtras: [MenuNode] {
        [.divider, zoomToSelection, physicalSize, magnifier, .divider, theme]
    }

    static let cropAlertKey = "PDFEditor.reader.suppressCropAlert"
}

extension ReaderController {
    @objc func zoomToPhysicalSize(_ sender: Any?) {
        if let zoom = physicalZoom { model.request(.scale(zoom)) }
    }

    @objc func zoomToSelection(_ sender: Any?) {
        if let area = model.editor?.marquee.area { model.request(.area(page: area.page, rect: area.rect)) }
    }

    @objc func rectangularSelection(_ sender: Any?) {
        guard let editor = model.editor else { return }
        editor.use(editor.tool === editor.marquee ? editor.pointer : editor.marquee)
    }

    @objc func textSelection(_ sender: Any?) {
        model.editor.map { $0.use($0.pointer) }
    }

    @objc func cropToSelection(_ sender: Any?) {
        guard let editor = model.editor, let area = editor.marquee.area else { return }
        model.cancelFit()
        let crop = {
            guard let page = editor.doc.page(at: area.page) else { return }
            editor.perform(String(localized: "Crop")) { page.setBox("CropBox", to: area.rect) }
            editor.marquee.set(area.rect, on: area.page)
        }
        Task {
            let confirmed = await Confirm.ask(
                String(localized: "Cropping a PDF document doesn’t delete the content outside the selection."),
                info: String(localized: """
                The content outside the selection is hidden in \(PDFEditorApp.name), \
                but you might be able to view it in other applications.
                """),
                action: String(localized: "OK"),
                suppression: ViewCommands.cropAlertKey,
                on: editor.presenter
            )
            if confirmed { crop() }
        }
    }

    @objc func toggleMagnifier(_ sender: Any?) {
        model.magnifies.toggle()
    }

    @objc func theme(_ sender: Any?) {
        Theme.current = Theme(rawValue: MenuSender.tag(of: sender)) ?? .day
    }

    func viewState(for action: Selector, tag: Int) -> MenuState? {
        switch action {
        case #selector(zoomIn(_:)):
            return MenuState(enabled: model.canZoomIn)
        case #selector(zoomOut(_:)):
            return MenuState(enabled: model.canZoomOut)
        case #selector(fitWidth(_:)):
            return MenuState(enabled: model.canFit(.width), checked: model.fit == .width)
        case #selector(fitPage(_:)):
            return MenuState(enabled: model.canFit(.page), checked: model.fit == .page)
        case #selector(zoomToPhysicalSize(_:)):
            let zoom = physicalZoom
            let page = model.pageSizes.indices.contains(model.currentPage) ? model.pageSizes[model.currentPage] : .zero
            return MenuState(
                enabled: model.editor != nil,
                checked: zoom.map { abs($0 - model.zoom) * min(page.width, page.height) < 0.5 } == true,
                hidden: zoom == nil
            )
        case #selector(zoomToSelection(_:)):
            return MenuState(enabled: model.editor?.marquee.area != nil)
        case #selector(rectangularSelection(_:)):
            return MenuState(enabled: model.editor != nil && !model.contactSheet, checked: model.editor.map { $0.tool === $0.marquee } == true)
        case #selector(textSelection(_:)):
            return MenuState(enabled: model.editor != nil && !model.contactSheet, checked: model.editor.map { $0.tool === $0.pointer } == true)
        case #selector(cropToSelection(_:)):
            return MenuState(enabled: model.editor?.marquee.area != nil && !model.contactSheet)
        case #selector(toggleMagnifier(_:)):
            return MenuState(
                enabled: model.editor != nil && !model.contactSheet && !isEditingText,
                title: model.magnifies ? String(localized: "Hide Magnifier") : String(localized: "Show Magnifier")
            )
        case #selector(theme(_:)):
            return MenuState(checked: Theme.current.rawValue == tag)
        default:
            return nil
        }
    }
}
