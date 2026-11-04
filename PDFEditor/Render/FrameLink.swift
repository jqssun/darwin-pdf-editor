import AppKit
import CoreVideo

@MainActor
final class FrameLink: NSObject {
    private let tick: () -> Void
    private var stop: (() -> Void)?

    init(_ view: NSView, tick: @escaping () -> Void) {
        self.tick = tick
        super.init()
        if #available(macOS 14, *) {
            let link = view.displayLink(target: self, selector: #selector(_fire(_:)))
            link.add(to: .main, forMode: .common)
            stop = link.invalidate
        } else {
            stop = _start(on: view.window?.screen)
        }
    }

    func invalidate() {
        stop?()
        stop = nil
    }

    @objc private func _fire(_: Any?) {
        tick()
    }

    private func _start(on screen: NSScreen?) -> () -> Void {
        let display = screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
        var link: CVDisplayLink?
        CVDisplayLinkCreateWithCGDisplay(display ?? CGMainDisplayID(), &link)
        guard let link else { return {} }
        let frames = DispatchSource.makeUserDataAddSource(queue: .main)
        frames.setEventHandler { [self] in MainActor.assumeIsolated { _fire(nil) } }
        frames.activate()
        CVDisplayLinkSetOutputHandler(link) { @Sendable _, _, _, _, _ in
            frames.add(data: 1)
            return kCVReturnSuccess
        }
        CVDisplayLinkStart(link)
        return {
            CVDisplayLinkStop(link)
            frames.cancel()
        }
    }
}
