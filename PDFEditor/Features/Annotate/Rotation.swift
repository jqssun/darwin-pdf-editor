import CoreGraphics

@MainActor
enum Rotation {
    static func free(_ annot: Annot) -> Bool {
        guard AKCompat.isOn, let kind = annot.akKind, kind.rotates else { return false }
        return (annot.akModel ?? AKExtras.decode(annot.dict, store: annot.store)).map { $0.kind == kind } ?? true
    }

    static func turn(_ annot: Annot, by angle: CGFloat, crop: CGRect) {
        if free(annot), let kind = annot.akKind {
            var model = annot.akRotatable ?? AKExtras.fresh(annot, kind: kind)
            model.angle += angle
            return AKExtras.place(model, on: annot)
        }
        let degrees = Int((angle * 180 / .pi).rounded())
        let next = annot.rect.turned(degrees).clamped(in: crop)
        if AnnotationArt.drawer(for: annot) == nil, let form = annot.appearance {
            _turn(form, of: annot, by: degrees, into: next)
        }
        annot.rotation += degrees
        annot.rect = next
    }

    private static func _turn(_ form: PDFValue, of annot: Annot, by degrees: Int, into next: CGRect) {
        let rect = annot.rect
        guard let place = Appearance.placement(of: form, in: annot.store, onto: rect) else { return }
        let turned = rect.turned(degrees)
        let spin = CGAffineTransform(translationX: -rect.midX, y: -rect.midY)
            .concatenating(CGAffineTransform(rotationAngle: CGFloat(degrees) * .pi / 180))
            .concatenating(CGAffineTransform(translationX: rect.midX, y: rect.midY))
        let fit = CGAffineTransform(translationX: -turned.minX, y: -turned.minY)
            .concatenating(CGAffineTransform(scaleX: next.width / max(turned.width, 1e-6), y: next.height / max(turned.height, 1e-6)))
            .concatenating(CGAffineTransform(translationX: next.minX, y: next.minY))
        annot.setAppearance(Appearance.wrapping([(form, place.concatenating(spin).concatenating(fit))], rect: next, in: annot.store))
    }
}
