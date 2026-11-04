import QuartzCore

struct ZoomAnimation {
    let start: CFTimeInterval
    let duration: CFTimeInterval
    let from: CGFloat
    let to: CGFloat
    let anchor: CGPoint
    let onScreen: CGPoint
    let target: CGPoint
    let refits: Bool
}
