import CoreGraphics
import Foundation

enum Appearance {
    static func form(_ rect: CGRect, in store: PDFStore, marked: String? = nil, draw: (CGContext) -> Void) -> PDFValue? {
        let box = rect.standardized
        guard box.width > 0, box.height > 0,
              let data = PDFCanvas.page(CGRect(origin: .zero, size: box.size), draw: { context in
                  context.translateBy(x: -box.minX, y: -box.minY)
                  draw(context)
              }),
              let source = try? PDFStore(data: data),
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
    private struct _Entry {
        let dict: [String: PDFValue]
        let page: CGPDFPage?
    }

    private var cache: [Int: _Entry] = [:]

    @discardableResult
    func draw(_ annot: Annot, in context: CGContext) -> Bool {
        let dict = annot.dict
        let entry: _Entry
        if let hit = cache[annot.num], hit.dict == dict {
            entry = hit
        } else {
            entry = _Entry(dict: dict, page: Self._page(annot))
            cache[annot.num] = entry
        }
        guard let page = entry.page else { return false }
        context.saveGState()
        context.drawPDFPage(page)
        context.restoreGState()
        return true
    }

    func reset() {
        cache = [:]
    }

    private static func _page(_ annot: Annot) -> CGPDFPage? {
        guard let form = annot.appearance else { return nil }
        let rect = annot.rect
        guard let matrix = Appearance.placement(of: form, in: annot.store, onto: rect) else { return nil }
        let mini = PDFStore.blank()
        let doc = Doc(store: mini)
        let copied = mini.copy(form, from: annot.store, skip: ["Parent", "P"])
        let body = "q \(matrix.operands) cm /A Do Q"
        let box = rect.width > 0 && rect.height > 0 ? rect : rect.insetBy(dx: -1, dy: -1)
        let page = mini.add(.dict([
            "Type": .name("Page"), "MediaBox": .rect(box),
            "Resources": .dict(["XObject": .dict(["A": copied])]),
            "Contents": mini.add(.stream([:], Data(body.utf8)))
        ]))
        doc.insert([page], at: 0)
        return CGPDFDocument.open(mini.rewritten(.none))?.page(at: 1)
    }
}
