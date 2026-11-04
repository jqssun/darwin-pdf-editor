import CoreGraphics
import Foundation

@MainActor
enum Flattener {
    private static let live: Set = ["Link", "Sound", "Text"]
    private static let markup: Set = ["Highlight", "Underline", "StrikeOut", "Squiggly"]
    private static let noteSize: CGFloat = 20

    static func flatten(_ doc: Doc) -> Data {
        let store = doc.store
        var removed = _fields(doc)
        for page in doc.pages {
            let annots = page.annots
            let burned = annots.filter { !live.contains($0.subtype) }
            for widget in burned where widget.subtype == "Widget" && widget.isVisible && widget.appearance == nil {
                AnnotationArt.refresh(widget)
            }
            for annot in burned {
                page.remove(annot)
            }
            removed.formUnion(burned.map(\.num))
            for annot in annots where live.contains(annot.subtype) && annot.dict["Popup"] != nil {
                annot["Popup"] = nil
            }
            _burn(burned.filter { $0.isVisible && $0.isPrintable }, on: page)
            var notes: [Int: Annot] = [:]
            for annot in annots where markup.contains(annot.subtype) && annot.contents?.isEmpty == false {
                let note = _note(for: annot)
                page.insert(note)
                notes[annot.num] = note
            }
            for annot in annots where live.contains(annot.subtype) {
                guard let target = annot.dict["IRT"]?.ref, removed.contains(target) else { continue }
                annot["IRT"] = notes[target]?.ref
                if notes[target] == nil { annot["RT"] = nil }
            }
        }
        if let root = store.root {
            store.update(root) { catalog in
                for key in ["AcroForm", "NeedsRendering", "Perms"] {
                    catalog[key] = nil
                }
            }
        }
        doc.prune(removed)
        return store.rewritten(.kept)
    }

    private static func _fields(_ doc: Doc) -> Set<Int> {
        let store = doc.store
        var out: Set<Int> = []
        var queue = store.array(store.dict(doc.acroForm)["Fields"])
        while let node = queue.popLast() {
            guard let num = node.ref, out.insert(num).inserted else { continue }
            queue += store.array(store.dict(node)["Kids"])
        }
        return out
    }

    private static func _note(for markup: Annot) -> Annot {
        let frame = markup.rect
        let rect = CGRect(x: frame.maxX, y: frame.maxY - noteSize, width: noteSize, height: noteSize)
        let note = Annot.make("Text", rect: rect, in: markup.doc, author: markup.author)
        note.contents = markup.contents
        note.stroke = markup.stroke
        note.icon = AnnotateSettings.shared[.note].icon
        AnnotationArt.refresh(note)
        return note
    }

    private static func _burn(_ annots: [Annot], on page: Page) {
        let store = page.store
        var resources = page.resources
        var objects = store.dict(resources["XObject"])
        var states = store.dict(resources["ExtGState"])
        var properties = store.dict(resources["Properties"])
        var blends: [BlendMode: String] = [:]
        var body = ""
        for annot in annots {
            guard var form = annot.appearance, var matrix = Appearance.placement(of: form, in: store, onto: annot.rect) else { continue }
            // both ca and CA skipped as alpha baked into AP
            var state = ""
            let blend = annot.blend
            if blend != .normal {
                if store.dict(form)["Group"] == nil {
                    form = Appearance.wrapping([(form, matrix)], rect: annot.rect, in: store)
                    // isolated
                    store.update(form) { $0["Group"] = .dict(["S": .name("Transparency"), "I": .bool(true), "K": .bool(false)]) }
                    matrix = .identity
                }
                let key = blends[blend] ?? _free("Gx", in: states)
                blends[blend] = key
                states[key] = .dict(["Type": .name("ExtGState"), "BM": .name(blend.rawValue)])
                state = "/\(key) gs "
            }
            let name = _free("Fx", in: objects)
            objects[name] = form
            var paint = "q \(state)\(matrix.operands) cm /\(name) Do Q"
            if let layer = annot.dict["OC"] {
                let tag = _free("Ox", in: properties)
                properties[tag] = layer
                paint = "/OC /\(tag) BDC \(paint) EMC"
            }
            body += paint + "\n"
        }
        guard !body.isEmpty else { return }
        resources["XObject"] = .dict(objects)
        if !states.isEmpty { resources["ExtGState"] = .dict(states) }
        if !properties.isEmpty { resources["Properties"] = .dict(properties) }
        let old = page.dict["Contents"]
        let parts = store.resolve(old).array ?? old.map { [$0] } ?? []
        let head = parts.isEmpty ? [] : [store.add(.stream([:], Data("q\n".utf8)))] + parts
        let tail = store.add(.flate(Data(((parts.isEmpty ? "" : "Q\n") + body).utf8)))
        store.update(page.ref) { dict in
            dict["Contents"] = .array(head + [tail])
            dict["Resources"] = .dict(resources)
            if dict["PieceInfo"] != nil { dict["LastModified"] = PDFDate.value(Date()) }
        }
    }

    private static func _free(_ prefix: String, in names: [String: PDFValue]) -> String {
        var index = 0
        while names["\(prefix)\(index)"] != nil {
            index += 1
        }
        return "\(prefix)\(index)"
    }
}
