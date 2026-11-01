import AppKit
@testable import PDFEditor
import PDFKit
import XCTest

@MainActor
final class ImageStampTests: XCTestCase {
    private var directory: URL!

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appending(path: "stamps-\(UUID().uuidString)")
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testDefaultScaleCapsLongestSideWithoutUpscaling() {
        XCTAssertEqual(ImageStamp.scale(for: CGSize(width: 100, height: 400)), 223.125)
        XCTAssertEqual(ImageStamp.scale(for: CGSize(width: 892.5, height: 100)), 25)
        XCTAssertEqual(ImageStamp.scale(for: CGSize(width: 50, height: 30)), 30)
    }

    func testStoreSavesPngsKeepsOrderScaleAndSyncsWithDisk() throws {
        let store = ImageStamps(directory: directory)
        let first = try XCTUnwrap(store.add(NSImage(cgImage: ObjectsFixture.halves(), size: CGSize(width: 40, height: 20))))
        let second = try XCTUnwrap(store.add(NSImage(cgImage: ObjectsFixture.halves(width: 10, height: 30), size: .zero)))

        XCTAssertTrue(first.id.hasSuffix(".png"))
        XCTAssertNotEqual(first.id, second.id)
        XCTAssertEqual(first.scale, 20)
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appending(path: first.id).path))
        store.move(second, to: first)
        store.setScale(2, for: first.id)

        let reread = ImageStamps(directory: directory)
        XCTAssertEqual(reread.stamps.map(\.id), [second.id, first.id])
        XCTAssertEqual(reread.stamps.last?.scale, ImageStamp.minScale)
        XCTAssertEqual(reread.image(first.id)?.width, 40)

        reread.remove(second)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appending(path: second.id).path))
        try XCTUnwrap(ObjectsFixture.halves(width: 8, height: 4).data(as: .png)).write(to: directory.appending(path: "loose.png"))
        try FileManager.default.removeItem(at: directory.appending(path: first.id))
        XCTAssertEqual(ImageStamps(directory: directory).stamps, [ImageStamp(id: "loose.png", scale: 4)])
    }
}
