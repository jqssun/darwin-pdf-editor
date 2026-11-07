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
        var entries: [String: PDFValue] = [
            "Type": .name("XObject"), "Subtype": .name("Form"), "BBox": .rect(CGRect(origin: .zero, size: box.size)),
            "Resources": store.copy(resources ?? .dict([:]), from: source)
        ]
        if box.origin != .zero { entries["Matrix"] = .matrix(CGAffineTransform(translationX: box.minX, y: box.minY)) }
        return store.add(.flate(body, entries))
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

enum BlendMode: String, Codable, CaseIterable {
    case normal = "Normal"
    case multiply = "Multiply"
    case screen = "Screen"
    case overlay = "Overlay"
    case darken = "Darken"
    case lighten = "Lighten"
    case colorDodge = "ColorDodge"
    case colorBurn = "ColorBurn"
    case softLight = "SoftLight"
    case hardLight = "HardLight"
    case difference = "Difference"
    case exclusion = "Exclusion"
    case hue = "Hue"
    case saturation = "Saturation"
    case color = "Color"
    case luminosity = "Luminosity"

    static let offered: [BlendMode] = [.normal, .multiply]

    init?(pdf name: String) {
        self.init(rawValue: name == "Compatible" ? "Normal" : name)
    }

    var cg: CGBlendMode {
        CGBlendMode(rawValue: Int32(Self.allCases.firstIndex(of: self) ?? 0)) ?? .normal
    }

    var title: String {
        switch self {
        case .normal: String(localized: "Normal")
        case .multiply: String(localized: "Multiply")
        case .screen: String(localized: "Screen")
        case .overlay: String(localized: "Overlay")
        case .darken: String(localized: "Darken")
        case .lighten: String(localized: "Lighten")
        case .colorDodge: String(localized: "Color Dodge")
        case .colorBurn: String(localized: "Color Burn")
        case .softLight: String(localized: "Soft Light")
        case .hardLight: String(localized: "Hard Light")
        case .difference: String(localized: "Difference")
        case .exclusion: String(localized: "Exclusion")
        case .hue: String(localized: "Hue")
        case .saturation: String(localized: "Saturation")
        case .color: String(localized: "Color")
        case .luminosity: String(localized: "Luminosity")
        }
    }
}

extension CGContext {
    func blending(_ mode: BlendMode, _ body: () -> Void) {
        guard mode != .normal else { return body() }
        saveGState()
        setBlendMode(mode.cg)
        beginTransparencyLayer(auxiliaryInfo: nil)
        body()
        endTransparencyLayer()
        restoreGState()
    }
}

final class AppearanceRenderer {
    private enum _Key: Hashable {
        case page(Int)
        case annot(Int)
        case run([Int])
    }

    private struct _Batch {
        let file: CGPDFDocument?
        let size: Int
        let dicts: [Int: [String: PDFValue]]
        let parts: [(nums: [Int], page: Int?)]
        let slots: [Int: Int]
        let sources: Set<Int>
    }

    private static let capacity = 512
    private static let budget = 32 << 20

    private var batches: [_Key: (batch: _Batch, used: Int)] = [:]
    private var clock = 0
    private var bytes = 0

    @discardableResult
    func draw(_ annot: Annot, in context: CGContext) -> Bool {
        guard let page = _page(annot) else { return false }
        Self.draw(page, in: context)
        return true
    }

    enum Part {
        case page(CGPDFPage)
        case missing([Annot])
    }

    func parts(_ annots: [Annot]) -> [Part] {
        guard !annots.isEmpty else { return [] }
        let batch = _fresh(.run(annots.map(\.num)), annots)
        var rest = annots[...]
        return batch.parts.map { part in
            let slice = Array(rest.prefix(part.nums.count))
            rest = rest.dropFirst(part.nums.count)
            return part.page.flatMap { batch.file?.page(at: $0) }.map(Part.page) ?? .missing(slice)
        }
    }

    func page(for annot: Annot) -> CGPDFPage? {
        _page(annot)
    }

    func reset() {
        batches = [:]
        bytes = 0
    }

    func invalidate(_ touched: Set<Int>) {
        for (key, entry) in batches where !entry.batch.sources.isDisjoint(with: touched) {
            bytes -= entry.batch.size
            batches[key] = nil
        }
    }

    static func draw(_ page: CGPDFPage, in context: CGContext) {
        context.saveGState()
        context.drawPDFPage(page)
        context.restoreGState()
    }

    private func _page(_ annot: Annot) -> CGPDFPage? {
        let dict = annot.dict
        let shared = annot.page.map { owner in _shared(.page(owner.num)) { owner.annots } }
        let batch = shared.flatMap { $0.dicts[annot.num] == dict ? $0 : nil } ?? _fresh(.annot(annot.num), [annot])
        return batch.slots[annot.num].flatMap { batch.parts[$0].page }.flatMap { batch.file?.page(at: $0) }
    }

    private func _shared(_ key: _Key, _ annots: () -> [Annot]) -> _Batch {
        let batch = batches[key]?.batch ?? Self._build(annots(), split: true)
        _keep(batch, for: key)
        return batch
    }

    private func _fresh(_ key: _Key, _ annots: [Annot]) -> _Batch {
        let batch = batches[key].flatMap { found in annots.allSatisfy { found.batch.dicts[$0.num] == $0.dict } ? found.batch : nil }
            ?? Self._build(annots, split: false)
        _keep(batch, for: key)
        return batch
    }

    private func _keep(_ batch: _Batch, for key: _Key) {
        clock += 1
        bytes += batch.size - (batches.updateValue((batch, clock), forKey: key)?.batch.size ?? 0)
        while bytes > Self.budget || batches.count > Self.capacity,
              let oldest = batches.min(by: { $0.value.used < $1.value.used }), oldest.key != key
        {
            bytes -= oldest.value.batch.size
            batches[oldest.key] = nil
        }
    }

    private static func _build(_ annots: [Annot], split: Bool) -> _Batch {
        let mini = PDFStore.blank()
        let doc = Doc(store: mini)
        var map: [Int: Int] = [:]
        var pages: [PDFValue] = []
        var parts: [(nums: [Int], page: Int?)] = []
        var forms: [String: PDFValue] = [:]
        var body = ""
        var box = CGRect.null
        func flush() {
            guard !body.isEmpty else { return }
            pages.append(mini.add(.dict([
                "Type": .name("Page"), "MediaBox": .rect(box), "Resources": .dict(["XObject": .dict(forms)]),
                "Contents": mini.add(.stream([:], Data(body.utf8)))
            ])))
            parts[parts.count - 1].page = pages.count
            (forms, body, box) = ([:], "", .null)
        }
        for annot in annots {
            let rect = annot.rect
            guard let form = annot.appearance, let matrix = Appearance.placement(of: form, in: annot.store, onto: rect) else {
                flush()
                parts.append(([annot.num], nil))
                continue
            }
            if split { flush() }
            if body.isEmpty { parts.append(([], nil)) }
            let name = "A\(forms.count)"
            forms[name] = mini.copy(form, from: annot.store, map: &map, skip: ["Parent", "P"])
            body += "q \(matrix.operands) cm /\(name) Do Q\n"
            box = box.union(rect.width > 0 && rect.height > 0 ? rect : rect.insetBy(dx: -1, dy: -1))
            parts[parts.count - 1].nums.append(annot.num)
        }
        flush()
        doc.insert(pages, at: 0)
        let data = pages.isEmpty ? nil : mini.rewritten(.none)
        return _Batch(
            file: data.flatMap(CGPDFDocument.open),
            size: data?.count ?? 0,
            dicts: Dictionary(annots.map { ($0.num, $0.dict) }) { $1 },
            parts: parts,
            slots: Dictionary(parts.enumerated().flatMap { index, part in part.nums.map { ($0, index) } }) { $1 },
            sources: Set(map.keys)
        )
    }
}
