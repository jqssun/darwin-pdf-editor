import QuartzCore

struct ZoomAnimation {
    let from: CGFloat
    let to: CGFloat
    let anchor: CGPoint
    let onScreen: CGPoint
    let target: CGPoint
    let duration: CFTimeInterval

    func step(_ progress: CGFloat) -> (magnification: CGFloat, origin: CGPoint) {
        let eased = progress * progress * (3 - 2 * progress)
        let magnification = from + (to - from) * eased
        let screen = CGPoint(
            x: onScreen.x + (target.x - onScreen.x) * eased,
            y: onScreen.y + (target.y - onScreen.y) * eased
        )
        return (magnification, CGPoint(x: anchor.x - screen.x / magnification, y: anchor.y - screen.y / magnification))
    }
}
