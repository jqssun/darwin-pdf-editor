import QuartzCore
#if os(macOS)
import AppKit
import CoreVideo
#else
import UIKit
#endif

@MainActor
final class FrameLink: NSObject {
    private let tick: () -> Void
    private var stop: (() -> Void)?

    init(_ view: PlatformView, tick: @escaping () -> Void) {
        self.tick = tick
        super.init()
        #if os(macOS)
        if #available(macOS 14, *) {
            let link = view.displayLink(target: self, selector: #selector(_fire(_:)))
            link.add(to: .main, forMode: .common)
            stop = link.invalidate
        } else {
            stop = _start(on: view.window?.screen)
        }
        #else
        let screen = view.window?.windowScene?.screen
        let link = screen?.displayLink(withTarget: self, selector: #selector(_fire(_:)))
            ?? CADisplayLink(target: self, selector: #selector(_fire(_:)))
        link.add(to: .main, forMode: .common)
        stop = link.invalidate
        #endif
    }

    func invalidate() {
        stop?()
        stop = nil
    }

    @objc private func _fire(_: Any?) {
        tick()
    }

    #if os(macOS)
    private func _start(on screen: NSScreen?) -> () -> Void {
        var link: CVDisplayLink?
        CVDisplayLinkCreateWithCGDisplay(screen?.displayID ?? CGMainDisplayID(), &link)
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
    #endif
}
