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

    func testRotatingImageTurnsItAroundItsCenter() throws {
        let content = try page()
        let image = try XCTUnwrap(content.images.first)

        let after = try PageContent(data: ContentEditing.transform(image, to: ContentEditing.rotated(image.ctm, by: .pi / 2), in: content))

        assertFrame(after.images.first?.frame, CGRect(x: 150, y: 50, width: 100, height: 200))
    }

    func testDeletingImageDropsItAndItsData() throws {
        let content = try page()
        let output = try ContentEditing.delete(XCTUnwrap(content.images.first), in: content)

        let after = try PageContent(data: output)
        XCTAssertTrue(after.images.isEmpty)
        XCTAssertFalse(after.reader.objects.values.contains { $0["Subtype"] == .name("Image") })
    }

    func testPlacedImageIsJPEGWithSoftMaskFittedToFrame() throws {
        let content = try PageContent(data: EditFixture.quartz { _ in })
        let picture = EditFixture.image(width: 30, height: 30, color: CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 0.5))

        let output = try ContentEditing.place(picture, frame: CGRect(x: 10, y: 20, width: 60, height: 60), replacing: nil, in: content)

        let after = try PageContent(data: output)
        let image = try XCTUnwrap(after.images.first)
        assertFrame(image.frame, CGRect(x: 10, y: 20, width: 60, height: 60))
        let dict = after.reader.resolve(image.ref)
        XCTAssertEqual(dict["Filter"], .name("DCTDecode"))
        XCTAssertEqual(after.reader.resolve(dict["SMask"])["ColorSpace"], .name("DeviceGray"))
    }

    func testReplacingImageKeepsItsPlace() throws {
        let content = try page()
        let image = try XCTUnwrap(content.images.first)
        let picture = EditFixture.image(width: 10, height: 10, color: CGColor(srgbRed: 0, green: 1, blue: 0, alpha: 1))

        let output = try ContentEditing.place(
            picture,
            frame: ContentEditing.fitted(CGSize(width: 10, height: 10), in: image.frame),
            replacing: image,
            in: content
        )

        let after = try PageContent(data: output)
        XCTAssertEqual(after.images.count, 1)
        assertFrame(after.images.first?.frame, CGRect(x: 150, y: 100, width: 100, height: 100))
        XCTAssertNil(after.reader.resolve(after.images[0].ref)["SMask"])
    }
}
