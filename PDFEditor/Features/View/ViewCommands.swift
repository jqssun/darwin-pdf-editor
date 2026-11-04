import AppKit

extension ViewCommands {
    static var physicalSize: MenuNode {
        .command(String(localized: "Physical Size"), #selector(ReaderWindowController.zoomToPhysicalSize(_:)))
    }

    static var zoomToSelection: MenuNode {
        .command(String(localized: "Zoom to Selection"), #selector(ReaderWindowController.zoomToSelection(_:)), key: "*")
    }

    static var magnifier: MenuNode {
        .command(String(localized: "Show Magnifier"), #selector(ReaderWindowController.toggleMagnifier(_:)), key: MenuKey("`", []))
    }

    static var theme: MenuNode {
        .submenu(String(localized: "Theme"), Theme.menuOrder.map {
            .command($0.title, #selector(ReaderWindowController.theme(_:)), tag: $0.rawValue)
        })
    }

    static var tools: [MenuNode] {
        [
            magnifier,
            .divider,
            .command(String(localized: "Rectangular Selection"), #selector(ReaderWindowController.rectangularSelection(_:))),
            .command(String(localized: "Text Selection"), #selector(ReaderWindowController.textSelection(_:))),
            .command(String(localized: "Crop"), #selector(ReaderWindowController.cropToSelection(_:)), key: "k"),
            .divider
        ]
    }

    static var popupExtras: [MenuNode] {
        [.divider, zoomToSelection, physicalSize, magnifier, .divider, theme]
    }

    static let cropAlertKey = "PDFEditor.reader.suppressCropAlert"

    static func selectionItem(target: ReaderWindowController) -> NSToolbarItemGroup {
        let title = String(localized: "Rectangular Selection")
        let label = String(localized: "Selection")
        let group = NSToolbarItemGroup(
            itemIdentifier: .selection,
            images: [NSImage(systemSymbolName: "square.dashed", accessibilityDescription: title)].compactMap(\.self),
            selectionMode: .selectAny,
            labels: [label],
            target: target,
            action: #selector(ReaderWindowController.rectangularSelection(_:))
        )
        group.label = label
        group.toolTip = title
        group.subitems.first?.toolTip = title
        return group
    }
}

extension NSToolbarItem.Identifier {
    static let selection = Self("PDFEditor.selection")
}

extension ReaderWindowController {
    @objc func zoomToPhysicalSize(_ sender: Any?) {
        if let zoom = NSScreen.physicalZoom(window?.screen) { model.request(.scale(zoom)) }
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
        guard let editor = model.editor, let area = editor.marquee.area, let window else { return }
        model.cancelFit()
        let crop = {
            guard let page = editor.doc.page(at: area.page) else { return }
            editor.perform(String(localized: "Crop")) { page.setBox("CropBox", to: area.rect) }
            editor.marquee.set(area.rect, on: area.page)
        }
        guard !UserDefaults.standard.bool(forKey: ViewCommands.cropAlertKey) else { return crop() }
        let alert = NSAlert()
        alert.messageText = String(localized: "Cropping a PDF document doesn’t delete the content outside the selection.")
        alert.informativeText = String(localized: """
        The content outside the selection is hidden in \(PDFEditorApp.name), \
        but you might be able to view it in other applications.
        """)
        alert.addButton(withTitle: String(localized: "OK"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.showsSuppressionButton = true
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            if alert.suppressionButton?.state == .on { UserDefaults.standard.set(true, forKey: ViewCommands.cropAlertKey) }
            crop()
        }
    }

    @objc func toggleMagnifier(_ sender: Any?) {
        model.magnifies.toggle()
    }

    @objc func theme(_ sender: NSMenuItem) {
        Theme.current = Theme(rawValue: sender.tag) ?? .day
    }

    func validateView(_ item: NSMenuItem) -> Bool? {
        switch item.action {
        case #selector(zoomIn(_:)):
            return model.canZoomIn
        case #selector(zoomOut(_:)):
            return model.canZoomOut
        case #selector(fitWidth(_:)):
            item.state = model.fit == .width ? .on : .off
            return model.canFit(.width)
        case #selector(fitPage(_:)):
            item.state = model.fit == .page ? .on : .off
            return model.canFit(.page)
        case #selector(zoomToPhysicalSize(_:)):
            let zoom = NSScreen.physicalZoom(window?.screen)
            let page = model.pageSizes.indices.contains(model.currentPage) ? model.pageSizes[model.currentPage] : .zero
            item.state = zoom.map { abs($0 - model.zoom) * min(page.width, page.height) < 0.5 } == true ? .on : .off
            return zoom != nil && model.editor != nil
        case #selector(zoomToSelection(_:)):
            return model.editor?.marquee.area != nil
        case #selector(rectangularSelection(_:)):
            item.state = model.editor.map { $0.tool === $0.marquee } == true ? .on : .off
            return model.editor != nil && !model.contactSheet
        case #selector(textSelection(_:)):
            item.state = model.editor.map { $0.tool === $0.pointer } == true ? .on : .off
            return model.editor != nil && !model.contactSheet
        case #selector(cropToSelection(_:)):
            return model.editor?.marquee.area != nil && !model.contactSheet
        case #selector(toggleMagnifier(_:)):
            item.title = model.magnifies ? String(localized: "Hide Magnifier") : String(localized: "Show Magnifier")
            return model.editor != nil && !model.contactSheet && !(NSApp.keyWindow?.firstResponder is NSText)
        case #selector(theme(_:)):
            item.state = Theme.current.rawValue == item.tag ? .on : .off
            return true
        default:
            return nil
        }
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }

    static func physicalZoom(_ screen: NSScreen?) -> CGFloat? {
        guard let id = screen?.displayID, case let millimeters = CGDisplayScreenSize(id).width, millimeters > 0 else { return nil }
        let resolution = min(max(CGDisplayBounds(id).width / (millimeters / 25.4), 72), 360)
        return PageLayout.clamp(resolution / 72)
    }
}
