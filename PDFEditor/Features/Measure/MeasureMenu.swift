import AppKit

@MainActor
enum MeasureMenu {
    static var nodes: [MenuNode] {
        MeasureTool.allCases.map { .command($0.title, #selector(ReaderWindowController.measureTool(_:)), tag: $0.tag) }
    }
}

extension ReaderWindowController {
    @objc func measureTool(_ sender: NSMenuItem) {
        model.editor?.session(MeasureSession.self).select(MeasureTool(tag: sender.tag))
    }
}
