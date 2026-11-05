#if os(iOS)
import UIKit

struct Cursor: Hashable {
    private enum Shape: Hashable {
        case system
        case beam
        case cross
        case hand
        case resize(CGFloat)
        case hidden
    }

    private let shape: Shape

    static let arrow = Cursor(shape: .system)
    static let iBeam = Cursor(shape: .beam)
    static let crosshair = Cursor(shape: .cross)
    static let openHand = Cursor(shape: .hand)
    static let closedHand = Cursor(shape: .hand)
    static let pointingHand = Cursor(shape: .system)
    static let resizeLeftRight = resize(along: CGVector(dx: 1, dy: 0))
    static let resizeUpDown = resize(along: CGVector(dx: 0, dy: 1))
    static let invisible = Cursor(shape: .hidden)

    @MainActor static var current = Cursor.arrow

    static func resize(along axis: CGVector) -> Cursor {
        Cursor(shape: .resize(CGFloat(axis.sector) * .pi / 4 + .pi / 2))
    }

    @MainActor
    func set() {
        Cursor.current = self
    }

    @MainActor
    var style: UIPointerStyle? {
        switch shape {
        case .system:
            return nil
        case .beam:
            return UIPointerStyle(shape: .verticalBeam(length: 20))
        case .cross:
            let path = UIBezierPath(rect: CGRect(x: -0.75, y: -9, width: 1.5, height: 18))
            path.append(UIBezierPath(rect: CGRect(x: -9, y: -0.75, width: 18, height: 1.5)))
            return UIPointerStyle(shape: .path(path))
        case .hand:
            return Self._arrows([.top, .right, .bottom, .left])
        case let .resize(angle):
            return Self._arrows([UIPointerAccessory.Position(angle: angle), UIPointerAccessory.Position(angle: angle + .pi)])
        case .hidden:
            return .hidden()
        }
    }

    @MainActor
    private static func _arrows(_ positions: [UIPointerAccessory.Position]) -> UIPointerStyle {
        let style = UIPointerStyle.system()
        style.accessories = positions.map { .arrow($0) }
        return style
    }
}
#endif
