import CoreGraphics
import Foundation

struct Page: Hashable, Identifiable {
    static let inheritable = ["Resources", "MediaBox", "CropBox", "Rotate"]
    static let drawn = ["Contents", "Resources", "MediaBox", "CropBox", "Rotate", "UserUnit"]
    static let letter = CGRect(x: 0, y: 0, width: 612, height: 792)

    let num: Int
    let doc: Doc

    static func == (lhs: Page, rhs: Page) -> Bool {
        lhs.num == rhs.num && lhs.doc === rhs.doc
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(num)
    }

    var id: Int {
        num
    }

    var store: PDFStore {
        doc.store
    }

    var ref: PDFValue {
        store.ref(num)
    }

    var dict: [String: PDFValue] {
        store.dict(ref)
    }

    var index: Int? {
        doc.index(of: self)
    }

    func attribute(_ key: String) -> PDFValue? {
        dict[key] ?? doc.inherited(key, of: num)
    }

    var drawing: [PDFValue?] {
        let own = dict
        return Self.drawn.map { own[$0] ?? doc.inherited($0, of: num) }
    }

    static func turns(from old: [PDFValue?], to new: [PDFValue?]) -> Int? {
        guard let spot = drawn.firstIndex(of: "Rotate") else { return nil }
        guard old.indices.allSatisfy({ $0 == spot || old[$0] == new[$0] }) else { return nil }
        let before = old[spot]?.int ?? 0, after = new[spot]?.int ?? 0
        guard before % 90 == 0, after % 90 == 0 else { return nil }
        return ((after - before) / 90 % 4 + 4) % 4
    }

    var portable: [String: PDFValue] {
        var own = dict
        own["Parent"] = nil
        own["Resources"] = attribute("Resources") ?? .dict([:])
        own["MediaBox"] = .rect(mediaBox)
        own["CropBox"] = attribute("CropBox").map { _ in .rect(cropBox) }
        own["Rotate"] = rotation == 0 ? nil : .int(rotation)
        return own
    }

    var mediaBox: CGRect {
        store.resolve(attribute("MediaBox")).rect ?? Self.letter
    }

    var cropBox: CGRect {
        Self.crop(store.resolve(attribute("CropBox")).rect, in: mediaBox)
    }

    var rotation: Int {
        Self.quarter(store.resolve(attribute("Rotate")).int ?? 0)
    }

    static func crop(_ crop: CGRect?, in media: CGRect) -> CGRect {
        guard let crop else { return media }
        let clipped = crop.intersection(media)
        return clipped.isNull || clipped.isEmpty ? media : clipped
    }

    static func quarter(_ degrees: Int) -> Int {
        ((degrees / 90 * 90) % 360 + 360) % 360
    }

    var resources: [String: PDFValue] {
        store.dict(attribute("Resources"))
    }

    var displaySize: CGSize {
        let box = cropBox
        return rotation % 180 == 0 ? box.size : CGSize(width: box.height, height: box.width)
    }

    var transform: CGAffineTransform {
        let box = cropBox
        let shift = CGAffineTransform(translationX: -box.minX, y: -box.minY)
        let turn: CGAffineTransform = switch rotation {
        case 90: CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: box.width)
        case 180: CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: box.width, ty: box.height)
        case 270: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: box.height, ty: 0)
        default: .identity
        }
        return shift.concatenating(turn)
    }

    func setRotation(_ degrees: Int) {
        store.update(ref) { $0["Rotate"] = .int(Self.quarter(degrees)) }
    }

    func setBox(_ key: String, to rect: CGRect?) {
        store.update(ref) { $0[key] = rect.map(PDFValue.rect) }
    }

    var annots: [Annot] {
        store.array(dict["Annots"]).compactMap { $0.ref.map { Annot(num: $0, doc: doc) } }
    }

    func insert(_ annot: Annot, at index: Int? = nil) {
        annot["P"] = ref
        _annots { list in list.insert(annot.ref, at: min(index ?? list.count, list.count)) }
    }

    func remove(_ annot: Annot) {
        _annots { list in list.removeAll { $0.ref == annot.num } }
    }

    @discardableResult
    func delete(_ doomed: [Annot]) -> Set<Int> {
        guard !doomed.isEmpty else { return [] }
        let all = annots
        var gone = Set(doomed.map(\.num))
        var queue = Array(gone)
        while let num = queue.popLast() {
            let popup = store.dict(store.ref(num))["Popup"]?.ref
            for annot in all where !gone.contains(annot.num)
                && (annot.num == popup || annot.dict["IRT"]?.ref == num || annot.subtype == "Popup" && annot.dict["Parent"]?.ref == num
                    || annot.widget?.num == num)
            {
                gone.insert(annot.num)
                queue.append(annot.num)
            }
        }
        let fields = all.filter { gone.contains($0.num) && $0.isWidget }.reduce(into: Set<Int>()) { $0.formUnion(doc.unlink($1)) }
        _annots { list in list.removeAll { $0.ref.map(gone.contains) == true } }
        return gone.union(fields)
    }

    func retarget(_ gone: Set<Int>, to target: (Int) -> Annot?) {
        guard !gone.isEmpty else { return }
        for annot in annots {
            guard let num = annot.dict["IRT"]?.ref, gone.contains(num) else { continue }
            let next = target(num)
            annot["IRT"] = next?.ref
            if next == nil { annot["RT"] = nil }
        }
    }

    private func _annots(_ change: (inout [PDFValue]) -> Void) {
        let holder = dict["Annots"]
        var list = store.array(holder)
        change(&list)
        if let num = holder?.ref, case .array? = store.object(num) {
            store.set(num, .array(list))
        } else {
            store.update(ref) { $0["Annots"] = list.isEmpty ? nil : .array(list) }
        }
    }

    func promote() {
        let list = store.array(dict["Annots"])
        guard list.contains(where: { $0.ref == nil && $0.dict != nil }) else { return }
        _annots { $0 = list.map { item in item.ref == nil && item.dict != nil ? store.add(item) : item } }
    }
}
