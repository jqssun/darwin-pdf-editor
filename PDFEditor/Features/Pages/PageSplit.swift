#if os(macOS)
import AppKit
#else
import UIKit
#endif

@MainActor
final class SplitTool: PageTool {
    let cuts: PageAnalysis<CGFloat>
    private var dragging: Page?

    init(cuts: PageAnalysis<CGFloat>) {
        self.cuts = cuts
    }

    var cursor: Cursor {
        .resizeLeftRight
    }

    func begin(_ hit: PageHit, editor: DocumentEditor) {
        dragging = nil
        let size = hit.page.displaySize
        let x = PageGeometry(page: hit.page, zoom: 1).viewPoint(hit.point).x
        let cut = cuts.value(hit.page)
        if hit.event.clickCount == 2 {
            cuts.set(cut == nil ? size.width / 2 : nil, for: hit.page)
        } else if let cut, abs(cut - x) <= 8 / hit.zoom {
            dragging = hit.page
        }
    }

    func drag(_ hit: PageHit, editor: DocumentEditor) {
        guard let dragging, dragging == hit.page else { return }
        let width = hit.page.displaySize.width
        cuts.set(min(max(PageGeometry(page: hit.page, zoom: 1).viewPoint(hit.point).x, width * 0.05), width * 0.95), for: hit.page)
    }

    func end(_ hit: PageHit, editor: DocumentEditor) {
        dragging = nil
    }

    func draws(_ layer: ToolLayer, on page: Page) -> Bool {
        layer == .decor && cuts.value(page) != nil
    }

    func draw(on page: Page, zoom: CGFloat, in context: CGContext) {
        guard let cut = cuts.value(page) else { return }
        let geometry = PageGeometry(page: page, zoom: 1)
        context.saveGState()
        context.setStrokeColor(PlatformColor.accent.cgColor)
        context.setLineWidth(2 / zoom)
        context.setLineDash(phase: 0, lengths: [6 / zoom, 4 / zoom])
        context.move(to: geometry.pagePoint(CGPoint(x: cut, y: 0)))
        context.addLine(to: geometry.pagePoint(CGPoint(x: cut, y: page.displaySize.height)))
        context.strokePath()
        context.restoreGState()
    }
}

extension PageEdits {
    static func split(_ page: Page, at cut: CGFloat) {
        guard let index = page.index else { return }
        let doc = page.doc, store = page.store, size = page.displaySize, back = page.transform.inverted()
        let halves = [
            CGRect(x: 0, y: 0, width: cut, height: size.height),
            CGRect(x: cut, y: 0, width: size.width - cut, height: size.height)
        ].map { $0.applying(back).standardized }
        doc.materialize(page)
        store.update(page.ref) { $0["Thumb"] = nil }
        var dict = page.dict
        for key in ["Annots", "B", "StructParents", "AA", "SeparationInfo"] {
            dict[key] = nil
        }
        let ref = store.add(.dict(dict))
        if let part = dict["DPart"], let last = store.dict(part)["End"] ?? store.dict(part)["Start"], last.ref == page.num {
            store.update(part) { $0["End"] = ref }
        }
        doc.insert([ref], at: index + 1)
        guard let other = ref.ref.flatMap(doc.page(num:)) else { return }
        for (half, box) in zip([page, other], halves) {
            for key in ["BleedBox", "TrimBox", "ArtBox"] {
                guard let rect = store.resolve(half.dict[key]).rect else { continue }
                let kept = rect.intersection(box)
                half.setBox(key, to: kept.isNull || kept.isEmpty ? nil : kept)
            }
            half.setBox("MediaBox", to: box)
            half.setBox("CropBox", to: box)
        }
        for annot in page.annots {
            let anchor = _root(annot)
            let center = CGPoint(x: anchor.rect.midX, y: anchor.rect.midY)
            guard !halves[0].contains(center), halves[1].contains(center) else { continue }
            page.remove(annot)
            other.insert(annot)
        }
    }

    private static func _root(_ annot: Annot) -> Annot {
        var current = (annot.subtype == "Popup" ? annot.parent : nil) ?? annot
        var seen: Set<Int> = [current.num]
        while let next = current.dict["IRT"]?.ref.map({ Annot(num: $0, doc: annot.doc) }), seen.insert(next.num).inserted {
            current = next
        }
        return current
    }
}
