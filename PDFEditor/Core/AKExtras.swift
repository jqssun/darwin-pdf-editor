import CoreGraphics
import Foundation

enum AKExtras {
    static let key = "AAPL:AKExtras"
    private static let object = "AAPL:AKAnnotationObject"
    private static let second = "AAPL:AKAnnotationV2"
    private static let snapshot = "AAPL:AKPDFAnnotationDictionary"
    private static let ignored: Set = ["AP", "M", "Popup", "Parent", key, "AAPL:Hash", "AAPL:PaperKit"]
    private static let dropped: Set = ["AP", key, "AAPL:PaperKit", "AAPL:Hash"]
    private static let junior: Set = [
        "AKInkAnnotation",
        "AKInkAnnotation2",
        "AKRedactionRectAnnotation",
        "AKFormTextBoxAnnotation",
        "AKNoteAnnotation",
        "AKHighlightAnnotation",
        "AKPopupAnnotation"
    ]
    private struct _Cache {
        var stamp: [Int] = []
        var models: [Int: AKAnnotation?] = [:]
    }

    @MainActor private static var cache = _Cache()

    @MainActor
    static func model(of annot: Annot) -> AKAnnotation? {
        guard AKCompat.isOn else { return nil }
        let store = annot.store
        let stamp = [ObjectIdentifier(store).hashValue, store.revision]
        if cache.stamp != stamp { cache = _Cache(stamp: stamp) }
        if let found = cache.models[annot.num] { return found }
        let found = read(annot)
        cache.models[annot.num] = found
        return found
    }

    static func fillAlpha(of annot: Annot) -> Double? {
        guard AKCompat.isOn, annot.dict[key] != nil, let base = annot.akBaseKind, base.fills || base == .image,
              let model = read(annot), model.kind?.fills == true else { return nil }
        return model.color("fillColorString")?.a
    }

    @MainActor
    static func place(_ model: AKAnnotation, on annot: Annot) {
        if let kind = model.kind, kind.rotates { annot.rect = bounds(of: model, kind: kind) }
        if let arrow = model.arrow, !MeasureArt.isMeasurement(annot) { _place(arrow, of: model, on: annot) }
        let store = annot.store
        var extras: [String: PDFValue] = [junior.contains(model.name) ? second : object: .string(model.blob.base64EncodedData())]
        extras[snapshot] = .dict(annot.dict.filter { !dropped.contains($0.key) })
        if let num = annot.dict[key]?.ref {
            store.set(num, .dict(extras))
        } else {
            annot[key] = store.add(.dict(extras))
        }
    }

    @MainActor
    static func rebase(_ copy: Annot, from source: Annot) {
        if let model = model(of: source) { place(model, on: copy) }
    }

    static func stale(_ old: [String: PDFValue], _ new: [String: PDFValue], touched: Set<Int>) -> Bool {
        guard let extras = new[key] else { return false }
        return extras.ref.map(touched.contains) == true || Set(old.keys).union(new.keys)
            .contains { !ignored.contains($0) && old[$0] != new[$0] }
    }

    static func remove(from annot: Annot) {
        if annot.dict[key] != nil { annot[key] = nil }
    }

    static func bounds(of model: AKAnnotation, kind: AKAnnotation.Kind) -> CGRect {
        let (pre, post) = kind.pads(width: model.strokeWidth)
        let box = model.extent.insetBy(dx: -pre, dy: -pre)
        let c = abs(cos(model.angle)), s = abs(sin(model.angle))
        let width = box.width * c + box.height * s, height = box.width * s + box.height * c
        return CGRect(x: box.midX - width / 2 - post, y: box.midY - height / 2 - post, width: width + 2 * post, height: height + 2 * post)
    }

    @MainActor
    static func sync(_ annot: Annot) {
        let prior = decode(annot.dict, store: annot.store)
        guard let kind = annot.akKind, prior == nil || prior?.kind == kind else { return remove(from: annot) }
        var model = model(of: annot) ?? fresh(annot, kind: kind)
        _fill(&model, from: annot, kind: kind)
        place(model, on: annot)
    }

    @MainActor
    static func fresh(_ annot: Annot, kind: AKAnnotation.Kind) -> AKAnnotation {
        var model = AKAnnotation(kind)
        _fill(&model, from: annot, kind: kind)
        guard kind.rotates else { return model }
        let turn = annot.rotation
        let pad = kind.border(width: model.strokeWidth) + annot.akEdge
        model.rectangle = kind == .doodle ? CGRect(bounding: annot.ink.joined()) : annot.rect.turned(turn).insetBy(dx: pad, dy: pad)
        model.angle = CGFloat(turn) * .pi / 180
        annot.rotation = 0
        return model
    }

    static func decode(_ dict: [String: PDFValue], store: PDFStore, resolve: ((PDFValue?) -> PDFValue)? = nil) -> AKAnnotation? {
        let look = resolve ?? { store.resolve($0) }
        let extras = look(dict[key]).dict ?? [:]
        guard let raw = look(extras[object]).data ?? look(extras[second]).data else { return nil }
        if let hit = decoded.object(forKey: raw as NSData) { return hit.model }
        let model = PDFValue.string(raw).text
            .flatMap { Data(base64Encoded: $0, options: .ignoreUnknownCharacters) }
            .flatMap(AKAnnotation.init(blob:))
        decoded.setObject(_Decoded(model), forKey: raw as NSData)
        return model
    }

    private final class _Decoded {
        let model: AKAnnotation?

        init(_ model: AKAnnotation?) {
            self.model = model
        }
    }

    // each commit rereads same blob
    nonisolated(unsafe) private static let decoded: NSCache<NSData, _Decoded> = {
        let cache = NSCache<NSData, _Decoded>()
        cache.countLimit = 64
        return cache
    }()

    static func read(_ annot: Annot) -> AKAnnotation? {
        let store = annot.store
        guard let model = decode(annot.dict, store: store) else { return nil }
        if _valid(model, annot.dict, store: store) { return model }
        guard store.isRecording else { return nil }
        guard let original = store.original(annot.num)?.dict else { return model }
        let look: (PDFValue?) -> PDFValue = { value in value?.ref.map { store.original($0) ?? .null } ?? value ?? .null }
        guard let before = decode(original, store: store, resolve: look) else { return nil }
        return _valid(before, original, store: store, resolve: look) ? model : nil
    }

    private static func _valid(
        _ model: AKAnnotation,
        _ dict: [String: PDFValue],
        store: PDFStore,
        resolve: ((PDFValue?) -> PDFValue)? = nil
    ) -> Bool {
        let look = resolve ?? { store.resolve($0) }
        if let shot = look(look(dict[key]).dict?[snapshot]).dict {
            var seen: Set<[Int]> = []
            return _same(dict, shot, top: true, look: look, seen: &seen)
        }
        guard model.name != "AKBorderMaskAnnotation", let rect = look(dict["Rect"]).rect?.standardized else { return true }
        guard let kind = model.kind, kind != .arrow else { return false }
        let drawn = bounds(of: model, kind: kind)
        let near = [(rect.minX, drawn.minX), (rect.minY, drawn.minY), (rect.width, drawn.width), (rect.height, drawn.height)]
        guard near.allSatisfy({ abs($0 - $1) <= 0.005 }) else { return false }
        guard kind.holdsText || kind == .textBox else { return true }
        return (AKShapeText.text(of: model)?.string ?? "") == (look(dict["Contents"]).text ?? "")
    }

    private static func _same(
        _ a: [String: PDFValue],
        _ b: [String: PDFValue],
        top: Bool,
        look: (PDFValue?) -> PDFValue,
        seen: inout Set<[Int]>
    ) -> Bool {
        let keys = a.keys.filter { !top || !ignored.contains($0) }
        guard keys.count == b.keys.count(where: { !top || !ignored.contains($0) }) else { return false }
        for key in keys {
            guard let x = a[key], let y = b[key], _equal(x, y, look: look, seen: &seen) else { return false }
        }
        return true
    }

    private static func _equal(_ x: PDFValue, _ y: PDFValue, look: (PDFValue?) -> PDFValue, seen: inout Set<[Int]>) -> Bool {
        if let m = x.ref, let n = y.ref {
            guard m != n, seen.insert([m, n]).inserted else { return true }
        }
        let (u, v) = (look(x), look(y))
        if let p = u.number, let q = v.number { return _near(p, q) }
        switch (u, v) {
        case (.null, .null), (.stream, .stream): return true
        case let (.bool(p), .bool(q)): return p == q
        case let (.name(p), .name(q)): return p == q
        case let (.string(p), .string(q)): return p == q
        case let (.array(p), .array(q)):
            return p.count == q.count && zip(p, q).allSatisfy { _equal($0, $1, look: look, seen: &seen) }
        case let (.dict(p), .dict(q)): return _same(p, q, top: false, look: look, seen: &seen)
        default: return false
        }
    }

    private static func _near(_ a: Double, _ b: Double) -> Bool {
        guard a != b else { return true }
        guard (a - b).isFinite else { return false }
        return abs(a - b) <= 1e-5 * max(1, abs(a), abs(b))
    }

    @MainActor
    private static func _fill(_ model: inout AKAnnotation, from annot: Annot, kind: AKAnnotation.Kind) {
        model["author"] = annot.author.map { .text($0) }
        model["modificationDate"] = annot.modified.map { .date($0) }
        if kind != .image {
            let width = kind == .textBox && !annot.hasBorder ? 0 : annot.borderWidth
            model["strokeWidth"] = .real(width)
            if !kind.isShape { model["dashed"] = .bool(!annot.dash.isEmpty) }
            model.setColor("strokeColorString", width > 0 ? annot.stroke : nil)
            model.setColor("fillColorString", annot.fill)
        }
        switch kind {
        case .textBox:
            let text = annot.attributedText
            model["annotationTextRTF"] = text.rtf.map { .data($0) }
            let attributes = text.length > 0 ? text.attributes(at: 0, effectiveRange: nil) : annot.textAttributes
            model["typingAttributesRTF"] = NSAttributedString(string: "a", attributes: attributes).rtf.map { .data($0) }
        case .arrow:
            guard let arrow = annot.akArrow else { break }
            model["startPoint"] = .point(arrow.start)
            model["endPoint"] = .point(arrow.end)
            model["midPoint"] = .point(arrow.mid)
            model["arrowHeadStyle"] = .int(arrow.style)
        case .doodle:
            model["path"] = .data(_path(annot.outline(closed: false) ?? _lines(annot.ink)))
        case .image:
            if model["imageAsData"] == nil, let png = _picture(annot)?.data(as: .png) { model["imageAsData"] = .data(png) }
        case .rect, .oval, .star, .polygon, .heart, .triangle, .speech, .thought:
            break
        }
        guard kind.holdsText, !MeasureArt.isMeasurement(annot) else { return }
        if model["typingAttributesRTF"] == nil {
            model["typingAttributesRTF"] = NSAttributedString(string: "a", attributes: AKShapeText.defaults).rtf
                .map { .data($0) }
        }
        let text = AKShapeText.text(of: model)
        model["attributedString"] = text.map { .object($0) }
        model["textIsClipped"] = .bool(text.flatMap { AKShapeText.layout(model, text: $0, curve: model.arrow) }?.clipped ?? false)
    }

    @MainActor
    private static func _place(_ arrow: AKArrowCurve, of model: AKAnnotation, on annot: Annot) {
        let label = AKShapeText.text(of: model) != nil || model["fillColorString"] != nil ? AKShapeText.box(of: model, curve: arrow) : nil
        guard arrow.straight else {
            annot.rect = arrow.drawingBounds(label: label).union(arrow.endingBounds)
            annot["LE"] = .array([arrow.style & 1, arrow.style & 2].map { .name($0 == 0 ? "None" : "ClosedArrow") })
            return
        }
        if let label { annot.rect = ShapeTool.lineRect(arrow.start, arrow.end, width: arrow.width).union(label.insetBy(dx: -6, dy: -2)) }
    }

    private static func _lines(_ strokes: [[CGPoint]]) -> CGPath {
        let path = CGMutablePath()
        for stroke in strokes where !stroke.isEmpty {
            path.addLines(between: stroke)
        }
        return path
    }

    private static func _path(_ path: CGPath) -> Data {
        var data = Data()
        func put(_ value: UInt32) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        path.applyWithBlock { element in
            let kind = element.pointee.type
            let count = switch kind {
            case .moveToPoint, .addLineToPoint: 1
            case .addQuadCurveToPoint: 2
            case .addCurveToPoint: 3
            default: 0
            }
            put(UInt32(kind.rawValue))
            put(UInt32(count))
            for index in 0 ..< count {
                let point = element.pointee.points[index]
                put(Float32(point.x).bitPattern)
                put(Float32(point.y).bitPattern)
            }
        }
        return data
    }

    @MainActor
    private static func _picture(_ annot: Annot) -> CGImage? {
        if let image = ImageStamp.image(of: annot) { return image }
        let rect = annot.rect
        guard let form = annot.appearance, let place = Appearance.placement(of: form, in: annot.store, onto: rect) else { return nil }
        let target = PDFStore.blank()
        let body = "q \(place.concatenating(CGAffineTransform(translationX: -rect.minX, y: -rect.minY)).operands) cm /A Do Q"
        let page = target.add(.dict([
            "Type": .name("Page"), "MediaBox": .rect(CGRect(origin: .zero, size: rect.size)),
            "Contents": target.add(.stream([:], Data(body.utf8))),
            "Resources": .dict(["XObject": .dict(["A": target.copy(form, from: annot.store)])])
        ]))
        Doc(store: target).insert([page], at: 0)
        return PageRaster.open(target.rewritten(.none)).flatMap { PageRaster.render($0, dpi: 144, gray: false) }
    }
}

extension Annot {
    var akBaseKind: AKAnnotation.Kind? {
        switch subtype {
        case "Square": .rect
        case "Circle": .oval
        case "FreeText": intent == "FreeTextCallout" ? nil : .textBox
        case "Line": .arrow
        case "Ink": .doodle
        case "Stamp": .image
        default: nil
        }
    }

    var akEdge: CGFloat {
        ["Square", "Circle", "FreeText"].contains(subtype) ? margin : 0
    }
}

@MainActor
extension Annot {
    var akModel: AKAnnotation? {
        AKExtras.model(of: self)
    }

    var akKind: AKAnnotation.Kind? {
        guard akBaseKind == .image, let kind = akModel?.kind, kind.isShape else { return akBaseKind }
        return kind
    }

    var akArrow: AKArrowCurve? {
        guard subtype == "Line", let line else { return nil }
        let model = akModel
        let center = CGPoint(x: (line.start.x + line.end.x) / 2, y: (line.start.y + line.end.y) / 2)
        let mid = model?.arrow.map { old in
            old.straight ? center : old.start == line.start && old.end == line.end ? old.mid : old.moved(start: line.start, end: line.end)
        } ?? center
        let ends = endings
        let style = (ends.start == "None" ? 0 : 1) + (ends.end == "None" ? 0 : 2)
        return AKArrowCurve(
            start: line.start,
            end: line.end,
            mid: mid,
            width: borderWidth,
            style: style,
            brush: model?.int("brushStyle") ?? 0 != 0
        )
    }

    var akCurve: AKArrowCurve? {
        akArrow.flatMap { $0.straight ? nil : $0 }
    }

    var akRotatable: AKAnnotation? {
        akModel.flatMap { $0.kind?.rotates == true ? $0 : nil }
    }

    var akTilt: CGFloat {
        akRotatable?.angle ?? 0
    }

    var akFrame: CGRect {
        guard let model = akRotatable, let kind = model.kind else { return rect }
        let pad = kind.border(width: model.strokeWidth) + akEdge
        return model.rectangle.insetBy(dx: -pad, dy: -pad)
    }

    func akLocal(_ point: CGPoint) -> CGPoint {
        let tilt = akTilt
        guard tilt != 0 else { return point }
        let box = akFrame
        return point.rotated(radians: -tilt, around: CGPoint(x: box.midX, y: box.midY))
    }
}

extension CGPoint {
    func rotated(radians angle: CGFloat, around center: CGPoint) -> CGPoint {
        let dx = x - center.x, dy = y - center.y
        return CGPoint(x: center.x + dx * cos(angle) - dy * sin(angle), y: center.y + dx * sin(angle) + dy * cos(angle))
    }
}
