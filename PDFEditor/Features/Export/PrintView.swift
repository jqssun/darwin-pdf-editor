import CoreGraphics
import Foundation

struct PrintLayout {
    let rotated: Bool
    let scale: CGFloat
    let transform: CGAffineTransform

    init(page: CGSize, area: CGRect, scale custom: CGFloat?, autoRotate: Bool = true) {
        rotated = autoRotate && (page.width > page.height) != (area.width > area.height)
        let size = rotated ? CGSize(width: page.height, height: page.width) : page
        scale = custom ?? min(area.width / size.width, area.height / size.height)
        var transform = CGAffineTransform(translationX: area.midX - size.width * scale / 2, y: area.midY - size.height * scale / 2)
            .scaledBy(x: scale, y: scale)
        if rotated {
            transform = transform.translatedBy(x: 0, y: page.width).rotated(by: -.pi / 2)
        }
        self.transform = transform
    }
}

enum PrintSettings {
    static let customKey = "PDFEditor.export.customPrintScale"
    static let scaleKey = "PDFEditor.export.printScale"
    static let fallback = 100.0
    static let percentSign = "%"

    static let formatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.minimum = 1
        formatter.maximum = 1000
        return formatter
    }()

    static var title: String {
        String(localized: "Scale")
    }

    static var fitTitle: String {
        String(localized: "Scale to Fit")
    }

    static var scaleTitle: String {
        String(localized: "Scale:")
    }

    static var custom: Bool {
        get { UserDefaults.standard.bool(forKey: customKey) }
        set { UserDefaults.standard.set(newValue, forKey: customKey) }
    }

    static var percent: Double {
        get { (UserDefaults.standard.object(forKey: scaleKey) as? Double) ?? fallback }
        set { UserDefaults.standard.set(newValue, forKey: scaleKey) }
    }

    static var scale: CGFloat? {
        custom ? percent / 100 : nil
    }

    static func summary(_ percent: Double?) -> String {
        percent.map { ($0 / 100).formatted(.percent) } ?? fitTitle
    }

    static func parse(_ text: String) -> Double? {
        var value: AnyObject?
        guard formatter.getObjectValue(&value, for: text, errorDescription: nil) else { return nil }
        return (value as? NSNumber)?.doubleValue
    }

    static func place(_ size: CGSize, in area: CGRect, context: CGContext, draw: () -> Void) {
        let layout = PrintLayout(page: size, area: area, scale: scale)
        context.saveGState()
        context.concatenate(layout.transform)
        draw()
        context.restoreGState()
    }
}
