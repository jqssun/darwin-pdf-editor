#if os(iOS)
import UIKit

extension FindBubble {
    func _setUp() {
        isUserInteractionEnabled = false
        layer.contents = image
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.35
        layer.shadowRadius = 1.5
        layer.shadowOffset = CGSize(width: 0, height: 1)
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: 4).cgPath
    }

    func _fade() async {
        UIView.animate(withDuration: 0.3, animations: { self.alpha = 0 }, completion: { _ in self.removeFromSuperview() })
    }
}
#endif
