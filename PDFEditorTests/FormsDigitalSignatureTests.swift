import AppKit
@testable import PDFEditor
import PDFKit
import XCTest

@MainActor
final class FormsDigitalSignatureTests: XCTestCase {
    private func identity() throws -> SecIdentity {
        let attrs = [kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom, kSecAttrKeySizeInBits: 256] as CFDictionary
        let key = try XCTUnwrap(SecKeyCreateRandomKey(attrs, nil))
        let pub = try [UInt8](XCTUnwrap(SecKeyCopyPublicKey(key).flatMap { SecKeyCopyExternalRepresentation($0, nil) }) as Data)
        let alg: [UInt8] = [0x30, 0x0A, 0x06, 0x08, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x04, 0x03, 0x02]
        let ec: [UInt8] = [0x06, 0x07, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x02, 0x01]
        let p256: [UInt8] = [0x06, 0x08, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x03, 0x01, 0x07]
        let name = _tlv(0x30, _tlv(0x31, _tlv(0x30, [0x06, 0x03, 0x55, 0x04, 0x03] + _tlv(0x0C, Array("Test Signer".utf8)))))
        let dates = _tlv(0x30, _tlv(0x17, Array("000101000000Z".utf8)) + _tlv(0x17, Array("491231235959Z".utf8)))
        let tbs = _tlv(0x30, [0x02, 0x01, 0x01] + alg + name + dates + name + _tlv(0x30, _tlv(0x30, ec + p256) + _tlv(0x03, [0] + pub)))
        let sig = try [UInt8](XCTUnwrap(SecKeyCreateSignature(key, .ecdsaSignatureMessageX962SHA256, Data(tbs) as CFData, nil)) as Data)
        let cert = try XCTUnwrap(SecCertificateCreateWithData(nil, Data(_tlv(0x30, tbs + alg + _tlv(0x03, [0] + sig))) as CFData))
        return try XCTUnwrap(SecIdentityCreate(nil, cert, key))
    }

    private func _tlv(_ tag: UInt8, _ body: [UInt8]) -> [UInt8] {
        let size = Array(withUnsafeBytes(of: body.count.bigEndian, Array.init).drop { $0 == 0 })
        return [tag] + (body.count < 0x80 ? [UInt8(body.count)] : [0x80 | UInt8(size.count)] + size) + body
    }

    private func signed() throws -> (editor: DocumentEditor, data: Data) {
        let editor = try FormsFixture.editor(FormsFixture.form())
        let sig = try XCTUnwrap(FormField.widgets(in: editor.document).first { $0.fieldName == "sig" })
        try DigitalSigning.place(identity(), into: sig, editor: editor)
        return try (editor, XCTUnwrap(editor.document.fileData))
    }

    func testSigningAppendsDetachedPKCS7RevisionWithLockAndAppearance() throws {
        let (editor, data) = try signed()
        let checks = DigitalSignature.checks(in: data)
        XCTAssertEqual(checks.count, 1)
        let check = try XCTUnwrap(checks.first)
        XCTAssertEqual(check.field, "sig")
        XCTAssertEqual(check.signer, "Test Signer")
        XCTAssertTrue(check.intact)
        XCTAssertTrue(check.complete)
        XCTAssertFalse(check.trusted)

        let reader = try PDFFileReader(data: data)
        let field = try XCTUnwrap(reader.signatureFields.first)
        let sig = try reader.dict(.ref(XCTUnwrap(field.value), 0))
        XCTAssertEqual(sig["Filter"], .name("Adobe.PPKLite"))
        XCTAssertEqual(sig["SubFilter"], .name("adbe.pkcs7.detached"))
        let reference = try XCTUnwrap(sig["Reference"]?.array?.first?.dict)
        XCTAssertEqual(reference["TransformMethod"], .name("FieldMDP"))
        XCTAssertEqual(reference["TransformParams"]?["Action"], .name("Include"))
        XCTAssertEqual(reference["TransformParams"]?["Fields"], .array([.string(Data("name".utf8))]))
        XCTAssertEqual(reader.dict(reader.dict(reader.trailer["Root"])["AcroForm"])["SigFlags"], .int(3))
        XCTAssertNotNil(reader.dict(reader.dict(.ref(field.ref, 0))["AP"])["N"])
        XCTAssertTrue(reader.annotations(tagged: DigitalSignature.tag).isEmpty)
        XCTAssertTrue(FormField.widgets(in: editor.document).first { $0.fieldName == "name" }?.isReadOnly == true)

        let page = try XCTUnwrap(PDFDocument(data: data)?.page(at: 0))
        XCTAssertFalse(page.annotations.contains { $0.type == "Stamp" })
        let context = try XCTUnwrap(CGContext(
            data: nil,
            width: 612,
            height: 792,
            bitsPerComponent: 8,
            bytesPerRow: 612 * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(.white)
        context.fill(CGRect(x: 0, y: 0, width: 612, height: 792))
        page.draw(with: .mediaBox, to: context)
        let pixels = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        let dark = (300 ..< 500).flatMap { x in (300 ..< 350).map { (x, $0) } }.filter { x, y in
            pixels[(791 - y) * 612 * 4 + x * 4] < 128
        }
        XCTAssertGreaterThan(dark.count, 50)
    }

    func testTamperedBytesInvalidateSignature() throws {
        var (_, data) = try signed()
        let range = try XCTUnwrap(data.range(of: Data("/Helvetica".utf8)))
        data.replaceSubrange(range, with: Data("/Helvetixa".utf8))
        XCTAssertEqual(DigitalSignature.checks(in: data).map(\.intact), [false])
    }
}
