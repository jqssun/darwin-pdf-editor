#if os(macOS)
import AppKit
#else
import UIKit
#endif

extension PlatformFont {
    static var standard: PlatformFont {
        PlatformFont(name: "Helvetica", size: 12) ?? .systemFont(ofSize: 12)
    }
}

#if os(macOS)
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
#else
typealias FontTraits = UIFontDescriptor.SymbolicTraits

extension UIFontDescriptor.SymbolicTraits {
    static let boldFontMask = traitBold
    static let italicFontMask = traitItalic
}

extension UIFont {
    static func member(of family: String, size: CGFloat, bold: Bool = false, italic: Bool = false, weight: Int = 5) -> UIFont? {
        guard hasFamily(family) else { return nil }
        let traits: FontTraits = [bold ? .traitBold : [], italic ? .traitItalic : []]
        guard let descriptor = UIFontDescriptor(fontAttributes: [.family: family]).withSymbolicTraits(traits) else { return nil }
        let font = UIFont(descriptor: descriptor, size: size)
        return font.familyName == family && font.fontDescriptor.symbolicTraits.isSuperset(of: traits) ? font : nil
    }

    static func hasFamily(_ family: String) -> Bool {
        !fontNames(forFamilyName: family).isEmpty
    }

    var family: String {
        familyName
    }

    var isBold: Bool {
        fontDescriptor.symbolicTraits.contains(.traitBold)
    }

    var isItalic: Bool {
        fontDescriptor.symbolicTraits.contains(.traitItalic)
    }

    func with(_ trait: FontTraits, _ on: Bool) -> UIFont {
        let traits = fontDescriptor.symbolicTraits
        guard let next = fontDescriptor.withSymbolicTraits(on ? traits.union(trait) : traits.subtracting(trait)) else { return self }
        let font = UIFont(descriptor: next, size: pointSize)
        return font.familyName == familyName && font.fontDescriptor.symbolicTraits.isSuperset(of: trait) == on ? font : self
    }

    func converted(toFamily family: String) -> UIFont {
        Self.member(of: family, size: pointSize, bold: isBold, italic: isItalic) ?? Self.member(of: family, size: pointSize) ?? self
    }

    func converted(toSize size: CGFloat) -> UIFont {
        withSize(size)
    }

    func resized(_ size: CGFloat) -> UIFont {
        UIFont(descriptor: fontDescriptor, size: size)
    }
}
#endif
