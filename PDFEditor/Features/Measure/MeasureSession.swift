import AppKit
import PDFKit
import SwiftUI

enum MeasureTool: CaseIterable, Identifiable {
    case calibrate, distance, area, perimeter

    var id: Self {
        self
    }

    var title: LocalizedStringKey {
        switch self {
        case .calibrate: "Calibrate"
        case .distance: "Distance"
        case .area: "Area"
        case .perimeter: "Perimeter"
        }
    }

    var symbol: String {
        switch self {
        case .calibrate: "scope"
        case .distance: "ruler"
        case .area: "square.dashed"
        case .perimeter: "pentagon"
        }
    }
}

@MainActor
final class MeasureSession: ObservableObject, EditorSession {
    static let mode = EditorMode.measure
    unowned let editor: DocumentEditor
    @Published private(set) var format: MeasureFormat
    private(set) lazy var calibrate = CalibrateTool(session: self)
    private(set) lazy var distance = DistanceTool(session: self)
    private(set) lazy var area = PolyTool(.area, session: self)
    private(set) lazy var perimeter = PolyTool(.perimeter, session: self)

    init(editor: DocumentEditor) {
        self.editor = editor
        let document = editor.document
        let found = document.pages.flatMap { page in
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

    func page(_ tool: MeasureTool) -> PageTool? {
        switch tool {
        case .calibrate: calibrate
        case .distance: distance
        case .area: area
        case .perimeter: perimeter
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
        if let vertex = vertices.min(by: { $0.distance(to: point) < $1.distance(to: point) }),
           vertex.distance(to: point) * hit.zoom <= 10
        {
            return vertex
        }
        return VertexTool.aligned(point, to: anchor, hit: hit)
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
