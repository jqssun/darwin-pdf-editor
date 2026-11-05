import Foundation

@MainActor
enum MeasureMenu {
    static var nodes: [MenuNode] {
        MeasureTool.allCases.map { .command($0.title, #selector(ReaderController.measureTool(_:)), tag: $0.tag) }
    }
}

extension ReaderController {
    @objc func measureTool(_ sender: Any?) {
        model.editor?.session(MeasureSession.self).select(MeasureTool(tag: MenuSender.tag(of: sender)))
    }
}
