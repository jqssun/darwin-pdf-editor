import AppKit
import CoreText
@testable import PDFEditor
import XCTest

@MainActor
final class ScanEnhanceTests: XCTestCase {
    private typealias F = ScanFixtures

    private func page(
        width: Int = 640,
        height: Int = 800,
        angle: CGFloat = 0,
        shadow: Bool = false,
        ink: NSColor = .black,
        gray: Bool = true
    ) -> CGImage {
        let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: gray ? CGColorSpaceCreateDeviceGray() : CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: (gray ? CGImageAlphaInfo.none : .noneSkipLast).rawValue
        )!
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        if shadow {
            let gradient = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceGray(),
                colors: [CGColor(gray: 0.45, alpha: 1), CGColor(gray: 0.95, alpha: 1)] as CFArray,
                locations: [0, 1]
            )!
            context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: width, y: 0), options: [])
        }
        context.translateBy(x: CGFloat(width) / 2, y: CGFloat(height) / 2)
        context.rotate(by: angle)
        context.translateBy(x: -CGFloat(width) / 2, y: -CGFloat(height) / 2)
        let font = NSFont.systemFont(ofSize: 15, weight: .semibold)
        for row in 0 ..< (height - 80) / 26 {
            let line = CTLineCreateWithAttributedString(NSAttributedString(
                string: String(
                    repeating: row % 3 == 2 ? "Mixed lines of text keep going here " : "The quick brown fox jumps over the lazy dog 1234 ",
                    count: 4
                ),
                attributes: [.font: font, .foregroundColor: ink]
            ))
            context.textPosition = CGPoint(x: 40, y: CGFloat(height - 60 - row * 26))
            CTLineDraw(line, context)
        }
        return context.makeImage()!
    }

    private func bent(_ bitmap: ScanBitmap, by amplitude: Double) -> ScanBitmap {
        var out = bitmap
        for y in 0 ..< bitmap.height {
            for x in 0 ..< bitmap.width {
                let t = 2 * Double(x) / Double(bitmap.width) - 1
                let source = y - Int((amplitude * (1 - t * t)).rounded())
                out.pixels[y * bitmap.width + x] = (0 ..< bitmap.height).contains(source) ? bitmap.pixels[source * bitmap.width + x] : 255
            }
        }
        return out
    }

    private func sharpness(_ bitmap: ScanBitmap) -> Double {
        let gray = bitmap.gray!
        let rows = (0 ..< gray.height).map { y in
            Double(gray.pixels[y * gray.width ..< (y + 1) * gray.width].count(where: { $0 < 128 }))
        }
        let total = rows.reduce(0, +)
        return rows.reduce(0) { $0 + $1 * $1 } / (total * total)
    }

    private func value(_ bitmap: ScanBitmap, _ x: Int, _ y: Int) -> [UInt8] {
        let index = (y * bitmap.width + x) * bitmap.channels
        return Array(bitmap.pixels[index ..< index + bitmap.channels])
    }

    func testBlackAndWhiteFlattensShadowedPaperAndKeepsInk() throws {
        let source = try XCTUnwrap(ScanBitmap(page(shadow: true), gray: true))

        let result = try XCTUnwrap(ScanFilter.apply(.blackAndWhite, to: source))

        XCTAssertTrue(result.isGray)
        XCTAssertLessThan(value(source, 20, 400)[0], 140)
        XCTAssertGreaterThan(value(result, 20, 400)[0], 245)
        XCTAssertGreaterThan(value(result, 620, 400)[0], 245)
        let ink = (0 ..< result.pixels.count).filter { source.pixels[$0] < 60 }
        XCTAssertLessThan(ink.map { Double(result.pixels[$0]) }.reduce(0, +) / Double(ink.count), 40)
    }

    func testDeskewMeasuresTiltAndLevelsLines() throws {
        let tilted = try XCTUnwrap(ScanBitmap(page(angle: 0.04), gray: true))

        let straight = ScanDeskew.straighten(tilted)

        XCTAssertEqual(try abs(XCTUnwrap(ScanDeskew.angle(of: tilted))), 0.04, accuracy: 0.008)
        XCTAssertEqual(straight.width, tilted.width)
        XCTAssertGreaterThan(sharpness(straight), sharpness(tilted) * 1.5)
    }

    func testDewarpStraightensBentLines() throws {
        let curved = try bent(XCTUnwrap(ScanBitmap(page(width: 800, height: 1000), gray: true)), by: 18)

        let fixed = try ScanDewarp.apply(XCTUnwrap(ScanDewarp.mesh(curved)), to: curved)

        XCTAssertGreaterThan(sharpness(fixed), sharpness(curved) * 1.3)
    }
}
