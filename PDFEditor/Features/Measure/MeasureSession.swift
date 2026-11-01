import AppKit
import PDFKit

@MainActor
final class MeasureSession: ObservableObject {
    private static let sessions = NSMapTable<DocumentEditor, MeasureSession>.weakToStrongObjects()

    unowned let editor: DocumentEditor
    @Published private(set) var format: MeasureFormat
    private(set) lazy var calibrate = CalibrateTool(session: self)
    private(set) lazy var distance = DistanceTool(session: self)
    private(set) lazy var area = PolyTool(.area, session: self)
    private(set) lazy var perimeter = PolyTool(.perimeter, session: self)

    static func of(_ editor: DocumentEditor) -> MeasureSession {
        if let session = sessions.object(forKey: editor) { return session }
        let session = MeasureSession(editor: editor)
        sessions.setObject(session, forKey: editor)
        return session
    }

    init(editor: DocumentEditor) {
        self.editor = editor
        let document = editor.document
        let found = (0 ..< document.pageCount).compactMap { document.page(at: $0) }.flatMap { page in
            page.annotations.filter(MeasureAnnotation.isMeasurement).map { (page, $0) }
        }
        var format = MeasureFormat.lastUsed
        let recovered = found.lazy.compactMap { ($0.1.value(forAnnotationKey: PDFAnnotationKey(rawValue: "/Measure")) as? [String: Any]) }
            .compactMap(MeasureFormat.recovered).first
        if let recovered {
            format.scale = recovered.scale
            format.unit = recovered.unit ?? format.unit
        }
        self.format = format
        for (page, old) in found {
            guard let wrapped = MeasureAnnotation.wrap(old) else { continue }
            wrapped.format = format
            page.removeAnnotation(old)
            page.addAnnotation(wrapped)
        }
    }

    var measurements: [(index: Int, annotation: MeasureAnnotation)] {
        (0 ..< editor.document.pageCount).flatMap { index in
            (editor.document.page(at: index)?.annotations ?? []).compactMap { $0 as? MeasureAnnotation }.map { (index, $0) }
        }
    }

    func add(_ annotation: MeasureAnnotation, on page: PDFPage, at index: Int, name: String) {
        let format = format
        editor.perform(name, on: index, change: { _ in
            page.addAnnotation(annotation)
            annotation.update(format)
        }, revert: { _ in
            page.removeAnnotation(annotation)
        })
    }

    func change(_ next: MeasureFormat, name: String) {
        let old = format
        guard next != old else { return }
        editor.perform(name, on: measurements.first?.index ?? 0, change: { _ in self._apply(next) }, revert: { _ in self._apply(old) })
    }

    func snap(_ point: CGPoint, from anchor: CGPoint?, hit: PageHit) -> CGPoint {
        guard !hit.event.modifierFlags.contains(.option) else { return point }
        let vertices = hit.page.annotations.compactMap { $0 as? MeasureAnnotation }.flatMap(\.anchors)
        if let vertex = vertices.min(by: { MeasureAnnotation.distance($0, point) < MeasureAnnotation.distance($1, point) }),
           MeasureAnnotation.distance(vertex, point) * hit.zoom <= 10
        {
            return vertex
        }
        return anchor.map { point.aligned(to: $0, within: 20 / hit.zoom) } ?? point
    }

    private func _apply(_ next: MeasureFormat) {
        format = next
        next.remember()
        for (index, annotation) in measurements {
            annotation.update(next)
            editor.redraw(page: index)
        }
    }
}
