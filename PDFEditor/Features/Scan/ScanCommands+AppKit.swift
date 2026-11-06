#if os(macOS)
import AppKit

extension ScanCommands {
    static var _device: [MenuNode] {
        let device = NSMenuItem()
        device.identifier = NSMenuItem.importFromDeviceIdentifier
        return [.system(device)]
    }
}
#endif
