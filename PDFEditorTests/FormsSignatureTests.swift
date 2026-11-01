import AppKit
@testable import PDFEditor
import PDFKit
import XCTest

@MainActor
final class FormsSignatureTests: XCTestCase {
    private func ink() -> InkSignature {
        InkSignature(strokes: [
            [InkPoint(x: 10, y: 10, width: 1.2), InkPoint(x: 40, y: 30, width: 1.8), InkPoint(x: 70, y: 12, width: 1.0)],
            [InkPoint(x: 20, y: 40, width: 1.5), InkPoint(x: 60, y: 40, width: 1.5)]
        ], color: .black)!
    }

    private func picture() throws -> CGImage {
        let context = try XCTUnwrap(CGContext(
            data: nil,
            width: 40,
            height: 20,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 40, height: 20))
        return try XCTUnwrap(context.makeImage())
    }

    func testButterworthHasUnityGainAndPrimingStartsOnFirstSample() {
        for stages in [Butterworth.finger, Butterworth.stylus] {
            var filter = Butterworth(stages)
            filter.prime(5, count: 100)
            XCTAssertEqual(filter(5), 5, accuracy: 1e-4)
            var value = 0.0
            for _ in 0 ..< 200 {
                value = filter(9)
            }
            XCTAssertEqual(value, 9, accuracy: 1e-3)
        }
        var smoother = InkSmoother(stylus: false)
        let first = smoother.add(InkPoint(x: 30, y: 40, width: 2))
        XCTAssertEqual(first.x, 30, accuracy: 1e-3)
        XCTAssertEqual(first.y, 40, accuracy: 1e-3)
        XCTAssertEqual(first.width, 2, accuracy: 0.2)
        let lagging = smoother.add(InkPoint(x: 60, y: 40, width: 2))
        XCTAssertGreaterThan(lagging.x, 30)
        XCTAssertLessThan(lagging.x, 60)
    }

    func testInkSignatureIsCroppedToInk() throws {
        let signature = ink()
        let points = signature.paths.flatMap(\.self)
        XCTAssertEqual(try XCTUnwrap(points.map(\.x).min()), 1.9, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(points.map(\.y).min()), 1.9, accuracy: 0.001)
        XCTAssertEqual(signature.size.width, 63.8, accuracy: 0.001)
        XCTAssertEqual(signature.size.height, 33.8, accuracy: 0.001)
    }

    func testStoreKeepsMySignaturesAsKeyedArchiveUnderPEKey() throws {
        let suite = "forms-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        let store = SignatureStore(defaults: defaults)
        let text = TextSignature(name: "Jane Doe", fontName: SignatureFonts.names[0], color: SignatureDefaults.palette[0])
        store.add(ink())
        store.add(text)
        try store.add(ImageSignature(image: picture()))

        let data = try XCTUnwrap(defaults.data(forKey: "myInkSignatures"))
        XCTAssertNotNil(try NSKeyedUnarchiver(forReadingFrom: data))
        let again = SignatureStore(defaults: defaults).mine
        XCTAssertEqual(again.map(\.uid), store.mine.map(\.uid))
        let inkBack = try XCTUnwrap(again[0] as? InkSignature)
        XCTAssertEqual(inkBack.paths, ink().paths)
        XCTAssertEqual(inkBack.width, 1.5)
        XCTAssertEqual(inkBack.pdfScale, 36)
        let textBack = try XCTUnwrap(again[1] as? TextSignature)
        XCTAssertEqual(textBack.name, "Jane Doe")
        XCTAssertEqual(textBack.fontName, SignatureFonts.names[0])
        XCTAssertEqual((again[2] as? ImageSignature)?.size, CGSize(width: 40, height: 20))

        store.remove(text)
        XCTAssertEqual(SignatureStore(defaults: defaults).mine.count, 2)
    }

    func testInkPlacementCentersAtPDFScale() throws {
        let editor = try FormsFixture.editor(FormsFixture.blank())
        let signature = ink()
        SignaturePlacement.place(signature, type: .mine, at: CGPoint(x: 150, y: 150), page: 0, editor: editor)
        let placed = try XCTUnwrap(editor.document.page(at: 0)?.annotations.first)
        XCTAssertEqual(placed.bounds.height, 36, accuracy: 0.001)
        XCTAssertEqual(placed.bounds.midX, 150, accuracy: 0.001)
        XCTAssertEqual(placed.bounds.midY, 150, accuracy: 0.001)

        let data = try XCTUnwrap(editor.document.dataRepresentation())
        let raw = try XCTUnwrap(FormsFixture.object(in: data, containing: "/Subtype /Ink"))
        for key in ["/PDFEditorSignType 1", "/InkList [ [", "/BS << /W", "/F 4", "/AP"] {
            XCTAssertTrue(raw.contains(key), "\(key) missing in \(raw)")
        }
    }

    func testTextAndImageSignaturesAreStampsWithSignType() throws {
        let editor = try FormsFixture.editor(FormsFixture.blank())
        SignaturePlacement.place(
            TextSignature(name: "Jane", fontName: SignatureFonts.names[0], color: .black),
            type: .customer,
            at: CGPoint(x: 100, y: 100),
            page: 0,
            editor: editor
        )
        try SignaturePlacement.place(ImageSignature(image: picture()), type: .mine, at: CGPoint(x: 200, y: 200), page: 0, editor: editor)

        let data = try XCTUnwrap(editor.document.dataRepresentation())
        let text = try XCTUnwrap(FormsFixture.object(in: data, containing: "/PDFEditorSignType 2"))
        XCTAssertTrue(text.contains("/Subtype /Stamp") && text.contains("/AP"), text)
        let image = try XCTUnwrap(FormsFixture.object(in: data, containing: "/PDFEditorSignType 1"))
        XCTAssertTrue(image.contains("/Subtype /Stamp"), image)
        XCTAssertNotNil(FormsFixture.object(in: data, containing: "/Subtype /Image"))
    }

    func testImageSignatureKeepsItsLookAfterReopenAndMove() throws {
        let editor = try FormsFixture.editor(FormsFixture.blank())
        try SignaturePlacement.place(ImageSignature(image: picture()), type: .mine, at: CGPoint(x: 150, y: 150), page: 0, editor: editor)
        let reopened = try FormsFixture.editor(XCTUnwrap(editor.document.dataRepresentation()))
        let signature = try XCTUnwrap(reopened.document.page(at: 0)?.annotations.first)
        signature.bounds = signature.bounds.offsetBy(dx: 60, dy: 0)
        let center = CGPoint(x: signature.bounds.midX, y: signature.bounds.midY)

        let page = try XCTUnwrap(PDFDocument(data: XCTUnwrap(reopened.document.dataRepresentation()))?.page(at: 0))
        let context = try XCTUnwrap(CGContext(
            data: nil,
            width: 300,
            height: 300,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        page.draw(with: .cropBox, to: context)
        let pixels = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        let offset = (300 - 1 - Int(center.y)) * context.bytesPerRow + Int(center.x) * 4
        XCTAssertGreaterThan(pixels[offset], 200)
        XCTAssertLessThan(pixels[offset + 1], 80)
        XCTAssertLessThan(pixels[offset + 2], 80)
    }

    func testPlacementStaysInsideCropBox() throws {
        let page = try XCTUnwrap(PDFDocument(data: FormsFixture.blank())?.page(at: 0))
        let rect = SignaturePlacement.rect(for: ink(), at: CGPoint(x: 295, y: 2), on: page)
        XCTAssertTrue(page.bounds(for: .cropBox).contains(rect))
        XCTAssertEqual(rect.height, 36, accuracy: 0.001)
    }

    func testSigningFieldFitsSignatureLocksFieldsAndClearUndoes() throws {
        let editor = try FormsFixture.editor(FormsFixture.form())
        let widgets = FormField.widgets(in: editor.document)
        let sig = try XCTUnwrap(widgets.first { $0.fieldName == "sig" })
        let name = try XCTUnwrap(widgets.first { $0.fieldName == "name" })
        let agree = try XCTUnwrap(widgets.first { $0.fieldName == "agree" })

        SignaturePlacement.place(ink(), type: .mine, into: sig, editor: editor)
        let placed = SignaturePlacement.signatures(in: sig)
        XCTAssertEqual(placed.count, 1)
        XCTAssertTrue(try sig.bounds.contains(XCTUnwrap(placed.first).bounds))
        XCTAssertTrue(name.isReadOnly)
        XCTAssertFalse(agree.isReadOnly)

        SignaturePlacement.clear(sig, editor: editor)
        XCTAssertTrue(SignaturePlacement.signatures(in: sig).isEmpty)
        XCTAssertFalse(name.isReadOnly)
        editor.undoManager.undo()
        XCTAssertEqual(SignaturePlacement.signatures(in: sig).count, 1)
        XCTAssertTrue(name.isReadOnly)

        FormFiller().reset(editor: editor)
        XCTAssertTrue(SignaturePlacement.signatures(in: sig).isEmpty)
        XCTAssertFalse(name.isReadOnly)
    }

    func testSignatureToolPlacesIntoFieldUnderClickThenReturnsToPointer() throws {
        let editor = try FormsFixture.editor(FormsFixture.form())
        let page = try XCTUnwrap(editor.document.page(at: 0))
        editor.use(SignatureTool(TextSignature(name: "Jane", fontName: SignatureFonts.names[0], color: .black), type: .customer))

        editor.tool.begin(FormsFixture.hit(page, CGPoint(x: 400, y: 320)), editor: editor)
        let sig = try XCTUnwrap(FormField.widgets(in: editor.document).first { $0.fieldName == "sig" })
        XCTAssertEqual(SignaturePlacement.signatures(in: sig).first?.value(forAnnotationKey: .signType) as? Int, 2)
        XCTAssertTrue(editor.tool === editor.pointer)
    }
}
