import AppKit
@testable import PDFEditor
import PDFKit
import XCTest

extension EditFixture {
    static func pixel(_ data: Data, at point: CGPoint) throws -> [Int] {
        try pixel(render(data), at: point)
    }

    static func render(_ data: Data, over: (CGContext) -> Void = { _ in }) throws -> CGContext {
        let page = try XCTUnwrap(CGPDFDocument(CGDataProvider(data: data as CFData)!)?.page(at: 1))
        let box = page.getBoxRect(.mediaBox)
        let context = try XCTUnwrap(ImageCodec.canvas(width: Int(box.width), height: Int(box.height)))
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(box)
        context.drawPDFPage(page)
        over(context)
        return context
    }

    static func pixel(_ context: CGContext, at point: CGPoint) throws -> [Int] {
        let pixels = try XCTUnwrap(context.data?.assumingMemoryBound(to: UInt8.self))
        let offset = (context.height - 1 - Int(point.y)) * context.bytesPerRow + Int(point.x) * 4
        return (0 ..< 3).map { Int(pixels[offset + $0]) }
    }

    static func decodedStreams(_ data: Data) throws -> String {
        try decodedStreams(PDFFileReader(data: data))
    }

    static func objects(_ reader: PDFFileReader) -> [PDFValue] {
        reader.entries.keys.compactMap(reader.object)
    }

    static func decodedStreams(_ reader: PDFFileReader) -> String {
        objects(reader).compactMap { value -> String? in
            guard case .stream = value, let decoded = try? reader.decoded(value) else { return nil }
            return String(decoding: decoded, as: UTF8.self)
        }.joined(separator: "\n")
    }

    static func image(width: Int, height: Int, color: CGColor) -> CGImage {
        let context = ImageCodec.canvas(width: width, height: height)!
        context.setFillColor(color)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
    }
}

final class EditRedactTests: XCTestCase {
    private let secret = EditFixture.page("BT /F1 20 Tf 100 700 Td (secret word) Tj ET")

    func testBlackoutRemovesCoveredCharactersAndDrawsBox() throws {
        let content = try PageContent(data: secret)
        let area = content.glyphs[2].bounds.union(content.glyphs[3].bounds).insetBy(dx: 1, dy: 1)

        XCTAssertTrue(try Redactor.redact(content, areas: [area], style: .blackout))

        let output = try EditFixture.saved(content)
        XCTAssertEqual(try PageContent(data: output).glyphs.map(\.text).joined(), "seet word")
        let streams = try EditFixture.decodedStreams(output)
        XCTAssertFalse(streams.contains("secret"))
        XCTAssertEqual(try EditFixture.pixel(output, at: CGPoint(x: area.midX, y: area.midY)), [0, 0, 0])
    }

    func testEraseRemovesWithoutBox() throws {
        let content = try PageContent(data: secret)
        let area = content.glyphs[0].bounds.union(content.glyphs[5].bounds)

        XCTAssertTrue(try Redactor.redact(content, areas: [area], style: .erase))

        let output = try EditFixture.saved(content)
        XCTAssertEqual(try PageContent(data: output).glyphs.map(\.text).joined(), " word")
        XCTAssertEqual(try EditFixture.pixel(output, at: CGPoint(x: area.midX, y: area.midY)), [255, 255, 255])
    }

    func testNothingUnderAreaIsNoChange() throws {
        let area = CGRect(x: 10, y: 10, width: 20, height: 20)
        XCTAssertFalse(try Redactor.redact(PageContent(data: secret), areas: [area], style: .blackout))
    }
}
