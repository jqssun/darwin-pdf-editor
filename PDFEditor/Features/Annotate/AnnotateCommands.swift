import PDFKit
import SwiftUI

struct AnnotateCommands: Commands {
    @FocusedObject private var model: ReaderModel?
    @FocusedObject private var editor: DocumentEditor?

    var body: some Commands {
        CommandMenu("Annotate") {
            _item("Highlight", "h") { Annotate.select(.highlight, editor: $0) }
            _item("Underline", "u") { Annotate.select(.underline, editor: $0) }
            _item("Strikeout", "s") { Annotate.select(.strikeout, editor: $0) }
            _item("Text", "t") { Annotate.select(.text, editor: $0) }
            _item("Pen", "p") { Annotate.select(.pen, editor: $0) }
            _item("Eraser", "e") { Annotate.select(.eraser, editor: $0) }
            _item("Note", "n") { Annotate.select(.note, editor: $0) }
            _item("Stamp", nil) { Annotate.select(.stamp, editor: $0) }
            _item("Signature", nil) { SignatureList.present(editor: $0) }
            Divider()
            _item("Rectangle", "r") { Annotate.select(ShapeKind.rect, editor: $0) }
            _item("Oval", "o") { Annotate.select(ShapeKind.ellipse, editor: $0) }
            _item("Polyline", nil) { Annotate.select(ShapeKind.polyline, editor: $0) }
            _item("Polygon", nil) { Annotate.select(ShapeKind.polygon, editor: $0) }
            _item("Line", "l") { Annotate.select(ShapeKind.line, editor: $0) }
            _item("Arrow", "a") { Annotate.select(ShapeKind.arrow, editor: $0) }
            _item("Double Arrow", "d") { Annotate.select(ShapeKind.doubleArrow, editor: $0) }
            Divider()
            Menu("Color") {
                ForEach(0 ..< 4, id: \.self) { slot in
                    Button("Color \(slot + 1)") { model?.editor.map { Annotate.color(slot, editor: $0) } }
                        .keyboardShortcut(KeyEquivalent(Character(String(slot + 1))), modifiers: [.shift, .option, .command])
                }
                Button("Custom") { model?.editor.map { Annotate.color(nil, editor: $0) } }
                    .keyboardShortcut("5", modifiers: [.shift, .option, .command])
            }
            .disabled(model?.editor == nil)
            Divider()
            _arrange
        }
    }

    private var _selection: [PDFAnnotation] {
        editor?.tool === editor?.pointer ? editor?.pointer.selection ?? [] : []
    }

    @ViewBuilder private var _arrange: some View {
        let selection = _selection
        let single = selection.count == 1 ? selection.first : nil
        Menu("Rotate") {
            ForEach(QuarterTurn.allCases, id: \.self) { turn in
                Button(turn.title) { editor.map { Arrange.rotate(selection, turn, editor: $0) } }
            }
        }
        .disabled(!Arrange.canRotate(selection))
        Menu("Align") {
            ForEach(AnnotationAlignment.allCases, id: \.self) { alignment in
                if alignment == .top { Divider() }
                Button(alignment.title) { editor.map { Arrange.align(selection, to: alignment, editor: $0) } }
            }
        }
        .disabled(!Arrange.canAlign(selection))
        Button("Bring to Front") { if let editor, let single { Arrange.order(single, front: true, editor: editor) } }
            .disabled(!(single.map(Arrange.canBringToFront) ?? false))
        Button("Send to Back") { if let editor, let single { Arrange.order(single, front: false, editor: editor) } }
            .disabled(!(single.map(Arrange.canSendToBack) ?? false))
        Button("Crop Image") { if let editor, let single { Arrange.crop(single, editor: editor) } }
            .disabled(!Arrange.canCrop(selection))
    }

    private func _item(
        _ title: LocalizedStringKey,
        _ key: KeyEquivalent?,
        action: @escaping @MainActor (DocumentEditor) -> Void
    ) -> some View {
        Button(title) { model?.editor.map(action) }
            .keyboardShortcut(key.map { KeyboardShortcut($0, modifiers: [.control, .command]) })
            .disabled(model?.editor == nil)
    }
}
