import AppKit
@testable import PDFEditor
import PDFKit
import XCTest

final class EditImageTests: XCTestCase {
    private let frame = CGRect(x: 100, y: 100, width: 200, height: 100)

    private func page() throws -> PageContent {
        try PageContent(data: EditFixture.quartz { context in
            context.draw(EditFixture.image(width: 40, height: 20, color: CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)), in: self.frame)
        })
    }

    private func assertFrame(_ actual: CGRect?, _ expected: CGRect, file: StaticString = #filePath, line: UInt = #line) {
        guard let actual else { return XCTFail("no image", file: file, line: line) }
        for (a, e) in zip(
            [actual.minX, actual.minY, actual.width, actual.height],
            [expected.minX, expected.minY, expected.width, expected.height]
        ) {
            XCTAssertEqual(a, e, accuracy: 0.01, file: file, line: line)
        }
    }

    private func halves() throws -> PageContent {
        let context = try XCTUnwrap(ImageCodec.canvas(width: 40, height: 20))
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
        context.fill(CGRect(x: 20, y: 0, width: 20, height: 20))
        let image = try XCTUnwrap(context.makeImage())
        return try PageContent(data: EditFixture.quartz { $0.draw(image, in: self.frame) })
    }

    private func assertBlue(_ data: Data, in rect: CGRect, file: StaticString = #filePath, line: UInt = #line) throws {
        for point in [
            CGPoint(x: rect.minX + 5, y: rect.minY + 5),
            CGPoint(x: rect.midX, y: rect.midY),
            CGPoint(x: rect.maxX - 5, y: rect.maxY - 5)
        ] {
            let pixel = try EditFixture.pixel(data, at: point)
            XCTAssertTrue(pixel[2] > 200 && pixel[0] < 60, "\(pixel) at \(point)", file: file, line: line)
        }
    }

    func testCroppingReencodesOnlyKeptPixelsInPlace() throws {
        let content = try halves()
        let image = try XCTUnwrap(content.images.first)
        let area = CGRect(x: 200, y: 100, width: 100, height: 100)

        let output = try ContentEditing.crop(image, placed: image.ctm, to: area, in: content)

        let after = try PageContent(data: output)
        XCTAssertEqual(after.images.count, 1)
        assertFrame(after.images.first?.frame, area)
        XCTAssertEqual(after.reader.resolve(after.images[0].ref)["Width"], .int(20))
        try assertBlue(output, in: area)
        XCTAssertEqual(try EditFixture.pixel(output, at: CGPoint(x: 150, y: 150)), [255, 255, 255])
    }

    func testMovingImageOnlyChangesItsMatrix() throws {
        let content = try page()
        let image = try XCTUnwrap(content.images.first)
        assertFrame(image.frame, frame)
        let target = CGRect(x: 50, y: 400, width: 100, height: 50)

        let after = try PageContent(data: ContentEditing.transform(image, to: ContentEditing.moved(image.ctm, to: target), in: content))

        XCTAssertEqual(after.images.count, 1)
        assertFrame(after.images.first?.frame, target)
        guard case let .ref(num, _)? = after.reader.dict(after.reader.dict(after.page["Resources"])["XObject"])[after.images[0].name] else {
            return XCTFail("image is not referenced")
        }
        XCTAssertNotNil(after.reader.objects[num]?.dict, "image reference must point straight at the stream")
        XCTAssertEqual(try after.reader.decoded(after.images[0].ref), try content.reader.decoded(image.ref))
    }

    func testDeletingImageDropsItAndItsData() throws {
        let content = try page()
        let output = try ContentEditing.delete(XCTUnwrap(content.images.first), in: content)

        let after = try PageContent(data: output)
        XCTAssertTrue(after.images.isEmpty)
        XCTAssertFalse(after.reader.objects.values.contains { $0["Subtype"] == .name("Image") })
    }
}
