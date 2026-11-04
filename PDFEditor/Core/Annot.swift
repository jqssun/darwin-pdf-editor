import CoreGraphics
import Foundation

enum PrivateKey {
    static let defaultsKey = "PDFEditor.privatePrefix"
    static let fallback = "PDFE"

    static let hatch = "Hatch"
    static let widths = "Widths"
    static let stamp = "Stamp"
    static let signature = "Signature"
    static let digital = "Digital"
    static let rotate = "Rotate"

    static var prefix: String {
        UserDefaults.standard.string(forKey: defaultsKey).flatMap { isValid($0) ? $0 : nil } ?? fallback
    }

    static func isValid(_ prefix: String) -> Bool {
        prefix.utf8.count == 4 && prefix.utf8.allSatisfy { PDFLexer.isRegular($0) && $0 > 0x20 && $0 < 0x7F && $0 != UInt8(ascii: "#") }
    }

    static func key(_ name: String) -> String {
        prefix + "_" + name
    }
}

protocol PrivateData {
    var store: PDFStore { get }
    var ref: PDFValue { get }
}

extension PrivateData {
    func custom(_ key: String) -> PDFValue? {
        store.dict(ref)[PrivateKey.key(key)].map(store.resolve)
    }

    func setCustom(_ key: String, _ value: PDFValue?) {
        store.update(ref) { $0[PrivateKey.key(key)] = value }
    }
}

struct Quad: Hashable {
    var points: [CGPoint]

    init(_ points: [CGPoint]) {
        self.points = points
    }

    init(_ rect: CGRect) {
        points = [
            CGPoint(x: rect.minX, y: rect.minY),
            CGPoint(x: rect.maxX, y: rect.minY),
            CGPoint(x: rect.maxX, y: rect.maxY),
            CGPoint(x: rect.minX, y: rect.maxY)
        ]
    }

    init?(stored values: ArraySlice<Double>) {
        guard values.count == 8 else { return nil }
        let v = Array(values)
        let p = stride(from: 0, to: 8, by: 2).map { CGPoint(x: v[$0], y: v[$0 + 1]) }
        let along = CGPoint(x: p[1].x - p[0].x, y: p[1].y - p[0].y)
        let side = (p[2].x - p[0].x) * -along.y + (p[2].y - p[0].y) * along.x + (p[3].x - p[0].x) * -along.y + (p[3].y - p[0].y) * along.x
        points = side >= 0 ? p : [p[2], p[3], p[1], p[0]]
    }

    var bounds: CGRect {
        CGRect(bounding: points)
    }

    var stored: [Double] {
        points.flatMap { [Double($0.x), Double($0.y)] }
    }
}

struct Annot: Hashable, Identifiable, PrivateData {
    struct Flags: OptionSet, Hashable {
        let rawValue: Int
        static let invisible = Flags(rawValue: 1)
        static let hidden = Flags(rawValue: 2)
        static let print = Flags(rawValue: 4)
        static let noZoom = Flags(rawValue: 8)
        static let noRotate = Flags(rawValue: 16)
        static let noView = Flags(rawValue: 32)
        static let readOnly = Flags(rawValue: 64)
        static let locked = Flags(rawValue: 128)
        static let toggleNoView = Flags(rawValue: 256)
        static let lockedContents = Flags(rawValue: 512)
    }

    static let markups: Set = [
        "Text",
        "FreeText",
        "Line",
        "Square",
        "Circle",
        "Polygon",
        "PolyLine",
        "Highlight",
        "Underline",
        "Squiggly",
        "StrikeOut",
        "Caret",
        "Stamp",
        "Ink",
        "FileAttachment",
        "Sound",
        "Redact",
        "Projection"
    ]

    let num: Int
    let doc: Doc

    static func == (lhs: Annot, rhs: Annot) -> Bool {
        lhs.num == rhs.num && lhs.doc === rhs.doc
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(num)
    }

    var id: Int {
        num
    }

    static func make(_ subtype: String, rect: CGRect, in doc: Doc, author: String? = nil) -> Annot {
        let now = PDFDate.value(Date())
        var dict: [String: PDFValue] = [
            "Type": .name("Annot"), "Subtype": .name(subtype), "Rect": .rect(rect), "F": .int(Flags.print.rawValue),
            "NM": .text(UUID().uuidString), "M": now
        ]
        if markups.contains(subtype) {
            dict["CreationDate"] = now
            if let author, !author.isEmpty { dict["T"] = .text(author) }
        }
        return Annot(num: doc.store.add(.dict(dict)).ref ?? 0, doc: doc)
    }

    var store: PDFStore {
        doc.store
    }

    var ref: PDFValue {
        store.ref(num)
    }

    var dict: [String: PDFValue] {
        get { store.dict(ref) }
        nonmutating set { store.set(num, .dict(newValue)) }
    }

    subscript(key: String) -> PDFValue? {
        get { dict[key] }
        nonmutating set {
            var entries = dict
            entries[key] = newValue
            dict = entries
        }
    }

    func value(_ key: String) -> PDFValue {
        store.resolve(dict[key])
    }

    var page: Page? {
        doc.owner(of: num)
    }

    var subtype: String {
        value("Subtype").name ?? ""
    }

    var isMarkup: Bool {
        Self.markups.contains(subtype)
    }

    var rect: CGRect {
        get { value("Rect").rect ?? .zero }
        nonmutating set { self["Rect"] = .rect(newValue.standardized) }
    }

    var contents: String? {
        get { value("Contents").text.map { $0.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n") } }
        nonmutating set {
            self["Contents"] = newValue
                .flatMap { $0.isEmpty ? nil : .text($0.replacingOccurrences(of: "\r\n", with: "\r").replacingOccurrences(
                    of: "\n",
                    with: "\r"
                )) }
        }
    }

    var name: String? {
        value("NM").text
    }

    var author: String? {
        get { value("T").text }
        nonmutating set { self["T"] = newValue.map(PDFValue.text) }
    }

    var created: Date? {
        value("CreationDate").text.flatMap(PDFDate.date)
    }

    var modified: Date? {
        value("M").text.flatMap(PDFDate.date)
    }

    func touch() {
        self["M"] = PDFDate.value(Date())
    }

    var flags: Flags {
        get { Flags(rawValue: value("F").int ?? 0) }
        nonmutating set { self["F"] = newValue.isEmpty ? nil : .int(newValue.rawValue) }
    }

    var isVisible: Bool {
        flags.isDisjoint(with: [.hidden, .noView]) && subtype != "Popup"
    }

    var isPrintable: Bool {
        flags.contains(.print) && !flags.contains(.hidden)
    }

    var stroke: RGBA? {
        get { _color("C", alpha: value("CA").number ?? 1) }
        nonmutating set {
            var entries = dict
            Self._store(newValue, key: "C", in: &entries)
            // both ca and CA stay as alpha baked into AP
            entries["CA"] = newValue.flatMap { $0.visible && $0.a < 1 ? .real($0.a) : nil }
            dict = entries
        }
    }

    var fill: RGBA? {
        get { _color("IC", alpha: value("ca").number ?? value("CA").number ?? AKExtras.fillAlpha(of: self) ?? 1) }
        nonmutating set {
            var entries = dict
            Self._store(newValue, key: "IC", in: &entries)
            entries["ca"] = newValue.flatMap { $0.visible ? .real($0.a) : nil }
            dict = entries
        }
    }

    var borderWidth: CGFloat {
        if dict["BS"] != nil { return CGFloat(store.dict(dict["BS"])["W"].flatMap { store.resolve($0).number } ?? 1) }
        let border = store.array(dict["Border"])
        return border.count >= 3 ? store.resolve(border[2]).number ?? 1 : 1
    }

    var dash: [CGFloat] {
        guard dict["BS"] != nil else {
            let border = store.array(dict["Border"])
            return border.count >= 4 ? (store.resolve(border[3]).numbers ?? []).map { CGFloat($0) } : []
        }
        let style = store.dict(dict["BS"])
        guard store.resolve(style["S"]).name == "D" else { return [] }
        return (store.resolve(style["D"]).numbers ?? [3]).map { CGFloat($0) }
    }

    func setBorder(width: CGFloat, dash: [CGFloat] = []) {
        var entries = dict
        if subtype == "Stamp" {
            entries["BS"] = .dict(["W": .real(width)])
            entries["Border"] = .array([.int(0), .int(0), .real(width)])
        } else {
            var style: [String: PDFValue] = ["Type": .name("Border"), "W": .real(width), "S": .name(dash.isEmpty ? "S" : "D")]
            if !dash.isEmpty { style["D"] = .numbers(dash) }
            entries["BS"] = .dict(style)
            entries["Border"] = nil
        }
        dict = entries
    }

    var cloud: Double? {
        get {
            let effect = store.dict(dict["BE"])
            return store.resolve(effect["S"]).name == "C" ? store.resolve(effect["I"]).number ?? 0 : nil
        }
        nonmutating set { self["BE"] = newValue.map { .dict(["S": .name("C"), "I": .real($0)]) } }
    }

    var margin: CGFloat {
        get { value("RD").numbers?.first.map { CGFloat($0) } ?? 0 }
        nonmutating set { self["RD"] = newValue > 0 ? .numbers([CGFloat](repeating: newValue, count: 4)) : nil }
    }

    var quads: [Quad] {
        get {
            let values = value("QuadPoints").numbers ?? []
            return stride(from: 0, to: values.count - 7, by: 8).compactMap { Quad(stored: values[$0 ..< $0 + 8]) }
        }
        nonmutating set { self["QuadPoints"] = .array(newValue.flatMap(\.stored).map { .real($0) }) }
    }

    var ink: [[CGPoint]] {
        get {
            store.array(dict["InkList"]).map { path in
                let values = store.resolve(path).numbers ?? []
                return stride(from: 0, to: values.count - 1, by: 2).map { CGPoint(x: values[$0], y: values[$0 + 1]) }
            }
        }
        nonmutating set { self["InkList"] = .array(newValue.map { .numbers($0.flatMap { [$0.x, $0.y] }) }) }
    }

    var line: (start: CGPoint, end: CGPoint)? {
        get {
            guard let values = value("L").numbers, values.count == 4 else { return nil }
            return (CGPoint(x: values[0], y: values[1]), CGPoint(x: values[2], y: values[3]))
        }
        nonmutating set { self["L"] = newValue.map { .numbers([$0.start.x, $0.start.y, $0.end.x, $0.end.y]) } }
    }

    var endings: (start: String, end: String) {
        get {
            let names = store.array(dict["LE"]).map { store.resolve($0).name ?? "None" }
            return (names.first ?? "None", names.dropFirst().first ?? "None")
        }
        nonmutating set {
            self["LE"] = newValue == ("None", "None") ? nil : .array([.name(newValue.start), .name(newValue.end)])
        }
    }

    var vertices: [CGPoint] {
        get {
            let values = value("Vertices").numbers ?? []
            return stride(from: 0, to: values.count - 1, by: 2).map { CGPoint(x: values[$0], y: values[$0 + 1]) }
        }
        nonmutating set { self["Vertices"] = .numbers(newValue.flatMap { [$0.x, $0.y] }) }
    }

    var intent: String? {
        get { value("IT").name }
        nonmutating set { self["IT"] = newValue.map(PDFValue.name) }
    }

    var icon: String? {
        get { value("Name").name }
        nonmutating set { self["Name"] = newValue.map(PDFValue.name) }
    }

    var defaultAppearance: String? {
        get { value("DA").data.map { String(decoding: $0, as: UTF8.self) } }
        nonmutating set { self["DA"] = newValue.map { .string(Data($0.utf8)) } }
    }

    var defaultStyle: String? {
        get { value("DS").text }
        nonmutating set { self["DS"] = newValue.map(PDFValue.text) }
    }

    var richText: String? {
        get {
            let raw = value("RC")
            if raw.data != nil { return raw.text }
            return (try? store.decoded(raw)).map { PDFValue.string($0).text ?? String(decoding: $0, as: UTF8.self) }
        }
        nonmutating set { self["RC"] = newValue.map(PDFValue.text) }
    }

    var alignment: Int {
        get { value("Q").int ?? 0 }
        nonmutating set { self["Q"] = newValue == 0 ? nil : .int(newValue) }
    }

    var popup: Annot? {
        value("Popup") == .null ? nil : dict["Popup"]?.ref.map { Annot(num: $0, doc: doc) }
    }

    var parent: Annot? {
        dict["Parent"]?.ref.map { Annot(num: $0, doc: doc) }
    }

    var isOpen: Bool {
        get { value("Open") == .bool(true) }
        nonmutating set { self["Open"] = .bool(newValue) }
    }

    var state: String? {
        get { value("AS").name }
        nonmutating set { self["AS"] = newValue.map(PDFValue.name) }
    }

    var appearance: PDFValue? {
        let normal = store.dict(dict["AP"])["N"]
        guard let normal else { return nil }
        if case .stream = store.resolve(normal) { return normal }
        guard let state else { return nil }
        let picked = store.dict(normal)[state]
        return picked.flatMap { if case .stream = store.resolve($0) { $0 } else { nil } }
    }

    var states: [String] {
        guard case let .dict(normal) = store.resolve(store.dict(dict["AP"])["N"]) else { return [] }
        return normal.keys.sorted()
    }

    func setAppearance(_ form: PDFValue?) {
        self["AP"] = form.map { .dict(["N": $0]) }
    }

    /// highlights multiply like other viewers
    var blend: BlendMode {
        get { value("BM").name.flatMap(BlendMode.init(pdf:)) ?? (subtype == "Highlight" ? .multiply : .normal) }
        nonmutating set { self["BM"] = newValue == .normal && subtype != "Highlight" ? nil : .name(newValue.rawValue) }
    }

    var isSignature: Bool {
        get { custom(PrivateKey.signature) == .bool(true) }
        nonmutating set { setCustom(PrivateKey.signature, newValue ? .bool(true) : nil) }
    }

    var rotation: Int {
        get { ((custom(PrivateKey.rotate)?.int ?? 0) % 360 + 360) % 360 }
        nonmutating set {
            let turn = (Int((Double(newValue) / 90).rounded()) * 90 % 360 + 360) % 360
            setCustom(PrivateKey.rotate, turn == 0 ? nil : .int(turn))
        }
    }

    private func _color(_ key: String, alpha: Double) -> RGBA? {
        let parts = (value(key).numbers ?? []).map { Swift.max(0, Swift.min(1, $0)) }
        let rgb: (Double, Double, Double)? = switch parts.count {
        case 1: (parts[0], parts[0], parts[0])
        case 3: (parts[0], parts[1], parts[2])
        case 4: ((1 - parts[0]) * (1 - parts[3]), (1 - parts[1]) * (1 - parts[3]), (1 - parts[2]) * (1 - parts[3]))
        default: nil
        }
        return rgb.map { RGBA($0.0 * 255, $0.1 * 255, $0.2 * 255, alpha * 255) }
    }

    private static func _store(_ color: RGBA?, key: String, in entries: inout [String: PDFValue]) {
        guard let color, color.visible else {
            entries[key] = nil
            return
        }
        entries[key] = .array([.real(color.r), .real(color.g), .real(color.b)])
    }
}
