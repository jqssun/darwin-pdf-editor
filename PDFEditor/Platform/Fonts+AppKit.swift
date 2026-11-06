#if os(macOS)
import AppKit

typealias FontTraits = NSFontTraitMask

extension NSFont {
    static func member(of family: String, size: CGFloat, bold: Bool = false, italic: Bool = false, weight: Int = 5) -> NSFont? {
        let traits: NSFontTraitMask = [bold ? .boldFontMask : [], italic ? .italicFontMask : []]
        return NSFontManager.shared.font(withFamily: family, traits: traits, weight: weight, size: size)
    }

    static func hasFamily(_ family: String) -> Bool {
        NSFontManager.shared.availableMembers(ofFontFamily: family) != nil
    }

    var family: String {
        familyName ?? fontName
    }

    var isBold: Bool {
        fontDescriptor.symbolicTraits.contains(.bold)
    }

    var isItalic: Bool {
        fontDescriptor.symbolicTraits.contains(.italic)
    }

    func with(_ trait: FontTraits, _ on: Bool) -> NSFont {
        on ? NSFontManager.shared.convert(self, toHaveTrait: trait) : NSFontManager.shared.convert(self, toNotHaveTrait: trait)
    }

    func converted(toFamily family: String) -> NSFont {
        NSFontManager.shared.convert(self, toFamily: family)
    }

    func converted(toSize size: CGFloat) -> NSFont {
        NSFontManager.shared.convert(self, toSize: size)
    }

    func resized(_ size: CGFloat) -> NSFont {
        NSFont(descriptor: fontDescriptor, size: size) ?? self
    }
}
#endif
