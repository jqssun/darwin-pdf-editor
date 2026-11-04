import AppKit
import SwiftUI

enum MeasureTool: CaseIterable, Identifiable {
    case calibrate, distance, area, perimeter

    var id: Self {
        self
    }

    var title: String {
        switch self {
        case .calibrate: String(localized: "Calibrate")
        case .distance: String(localized: "Distance")
        case .area: String(localized: "Area")
        case .perimeter: String(localized: "Perimeter")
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
    @Published private(set) var format = MeasureFormat.lastUsed
    private(set) lazy var calibrate = CalibrateTool(session: self)
    private(set) lazy var distance = DistanceTool(session: self)
    private(set) lazy var area = PolyTool(.area, session: self)
    private(set) lazy var perimeter = PolyTool(.perimeter, session: self)

    init(editor: DocumentEditor) {
        self.editor = editor
        if let stored = measurements.lazy.compactMap({ MeasureArt.format(of: $0) }).first {
            format.scale = stored.scale
            format.unit = stored.unit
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

    var measurements: [Annot] {
        editor.doc.pages.flatMap { $0.annots.filter(MeasureArt.isMeasurement) }
    }

    func add(_ kind: MeasureKind, _ points: [CGPoint], to page: Page) {
        editor.perform(kind.name) {
            let annot = MeasureArt.make(kind, points, in: editor.doc)
            editor.add([annot], to: page, name: kind.name)
            MeasureArt.update(annot, format: format)
        }
    }

    func change(_ next: MeasureFormat, name: String) {
        guard next != format else { return }
        editor.group(name) {
            editor.perform(name) {
                for annot in measurements {
                    MeasureArt.update(annot, format: next)
                }
            }
            _set(next)
        }
    }

    func snap(_ point: CGPoint, from anchor: CGPoint?, hit: PageHit) -> CGPoint {
        guard !hit.event.modifierFlags.contains(.option) else { return point }
        let vertices = hit.page.annots.filter(MeasureArt.isMeasurement).flatMap(MeasureArt.anchors)
        if let vertex = vertices.min(by: { $0.distance(to: point) < $1.distance(to: point) }),
           vertex.distance(to: point) * hit.zoom <= 10
        {
            return vertex
        }
        return VertexTool.aligned(point, to: anchor, hit: hit)
    }

    private func _set(_ next: MeasureFormat) {
        let old = format
        format = next
        next.remember()
        editor.undoManager.registerUndo(withTarget: self) { $0._set(old) }
    }
}
