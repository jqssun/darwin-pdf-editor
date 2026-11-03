import CoreGraphics
import Foundation

enum Appearance {
    static func form(_ rect: CGRect, in store: PDFStore, marked: String? = nil, draw: (CGContext) -> Void) -> PDFValue? {
        canvas(rect, draw: draw).flatMap { form(rect, canvas: $0, in: store, marked: marked) }
    }

    static func canvas(_ rect: CGRect, draw: (CGContext) -> Void) -> Data? {
        let box = rect.standardized
        guard box.width > 0, box.height > 0 else { return nil }
        return PDFCanvas.page(CGRect(origin: .zero, size: box.size)) { context in
            context.translateBy(x: -box.minX, y: -box.minY)
            draw(context)
        }
    }

    static func form(_ rect: CGRect, canvas: Data, in store: PDFStore, marked: String? = nil) -> PDFValue? {
        let box = rect.standardized
        guard let source = try? PDFStore(data: canvas),
              let (contents, resources) = Doc.firstPage(of: source, { ($0.dict["Contents"], $0.attribute("Resources")) })
        else { return nil }
        var body = Data()
        if let marked { body.append(contentsOf: Array("/\(marked) BMC\n".utf8)) }
        let parts = source.array(contents)
        for part in parts.isEmpty ? [contents].compactMap(\.self) : parts {
            if let decoded = try? source.decoded(part) {
                body.append(decoded)
                body.append(0x0A)
            }
        }
        if marked != nil { body.append(contentsOf: Array("EMC\n".utf8)) }
        return store.add(.flate(body, [
            "Type": .name("XObject"), "Subtype": .name("Form"), "BBox": .rect(CGRect(origin: .zero, size: box.size)),
            "Matrix": .matrix(CGAffineTransform(translationX: box.minX, y: box.minY)),
            "Resources": store.copy(resources ?? .dict([:]), from: source)
        ]))
    }

    static func wrapping(_ parts: [(form: PDFValue, transform: CGAffineTransform)], rect: CGRect, in store: PDFStore) -> PDFValue {
        var objects: [String: PDFValue] = [:]
        var body = ""
        for (index, part) in parts.enumerated() {
            objects["F\(index)"] = part.form
            body += "q \(part.transform.operands) cm /F\(index) Do Q\n"
        }
        return store.add(.flate(Data(body.utf8), [
            "Type": .name("XObject"), "Subtype": .name("Form"), "BBox": .rect(rect), "Resources": .dict(["XObject": .dict(objects)])
        ]))
    }

    static func placement(of form: PDFValue, in store: PDFObjects, onto rect: CGRect) -> CGAffineTransform? {
        let info = store.dict(form)
        guard let box = store.resolve(info["BBox"]).rect else { return nil }
        let matrix = store.resolve(info["Matrix"]).matrix ?? .identity
        let shown = box.applying(matrix)
        guard shown.width > 0, shown.height > 0 else {
            return CGAffineTransform(translationX: rect.minX - shown.minX, y: rect.minY - shown.minY)
        }
        return CGAffineTransform(translationX: -shown.minX, y: -shown.minY)
            .concatenating(CGAffineTransform(scaleX: rect.width / shown.width, y: rect.height / shown.height))
            .concatenating(CGAffineTransform(translationX: rect.minX, y: rect.minY))
    }
}

final class AppearanceRenderer {
    private enum _Key: Hashable {
        case page(Int)
        case annot(Int)
    }

    private typealias _Slots = [Int: (page: CGPDFPage?, dict: [String: PDFValue])]

    private static let capacity = 8

    private var batches: [_Key: _Slots] = [:]
    private var recent: [_Key] = []

    @discardableResult
    func draw(_ annot: Annot, in context: CGContext) -> Bool {
        guard let page = _page(annot) else { return false }
        context.saveGState()
        context.drawPDFPage(page)
        context.restoreGState()
        return true
    }

    func reset() {
        batches = [:]
        recent = []
    }

    private func _page(_ annot: Annot) -> CGPDFPage? {
        let dict = annot.dict
        if let owner = annot.page, let slot = _batch(.page(owner.num), { owner.annots })[annot.num], slot.dict == dict {
            return slot.page
        }
        if let slot = _batch(.annot(annot.num), { [annot] })[annot.num], slot.dict == dict {
            return slot.page
        }
        let slots = Self._build([annot])
        _keep(slots, for: .annot(annot.num))
        return slots[annot.num]?.page
    }

    private func _batch(_ key: _Key, _ annots: () -> [Annot]) -> _Slots {
        let slots = batches[key] ?? Self._build(annots())
        _keep(slots, for: key)
        return slots
    }

    private func _keep(_ slots: _Slots, for key: _Key) {
        batches[key] = slots
        recent.removeAll { $0 == key }
        recent.append(key)
        if recent.count > Self.capacity {
            batches[recent.removeFirst()] = nil
        }
    }

    private static func _build(_ annots: [Annot]) -> _Slots {
        let mini = PDFStore.blank()
        let doc = Doc(store: mini)
        var map: [Int: Int] = [:]
        var pages: [PDFValue] = []
        var placed: [Int: (page: Int?, dict: [String: PDFValue])] = [:]
        for annot in annots {
            let rect = annot.rect
            guard let form = annot.appearance, let matrix = Appearance.placement(of: form, in: annot.store, onto: rect) else {
                placed[annot.num] = (nil, annot.dict)
                continue
            }
            let box = rect.width > 0 && rect.height > 0 ? rect : rect.insetBy(dx: -1, dy: -1)
            pages.append(mini.add(.dict([
                "Type": .name("Page"), "MediaBox": .rect(box),
                "Resources": .dict(["XObject": .dict(["A": mini.copy(form, from: annot.store, map: &map, skip: ["Parent", "P"])])]),
                "Contents": mini.add(.stream([:], Data("q \(matrix.operands) cm /A Do Q".utf8)))
            ])))
            placed[annot.num] = (pages.count, annot.dict)
        }
        doc.insert(pages, at: 0)
        let file = pages.isEmpty ? nil : CGPDFDocument.open(mini.rewritten(.none))
        return placed.mapValues { (page: $0.page.flatMap { file?.page(at: $0) }, dict: $0.dict) }
    }
}
