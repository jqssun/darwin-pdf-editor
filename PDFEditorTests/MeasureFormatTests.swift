@testable import PDFEditor
import XCTest

final class MeasureFormatTests: XCTestCase {
    private func format(
        _ unit: MeasureUnit,
        _ scale: MeasureScale? = nil,
        style: MeasureStyle = .fractional,
        precision: Int = 4
    ) -> MeasureFormat {
        MeasureFormat(scale: scale, unit: unit, style: style, precision: precision)
    }

    func testFractionRoundsHalfUpAndReduces() {
        XCTAssertEqual(Fraction(0, denominator: 4).text, "0")
        XCTAssertEqual(Fraction(0.25, denominator: 4).text, "1/4")
        XCTAssertEqual(Fraction(3, denominator: 4).text, "3")
        XCTAssertEqual(Fraction(12.4, denominator: 4).text, "12 1/2")
        XCTAssertEqual(Fraction(-1.5, denominator: 2).text, "-1 1/2")
        XCTAssertEqual(Fraction(0.01, denominator: 32).text, "0")
        XCTAssertEqual(Fraction(12.5, denominator: 1).text, "13")
        XCTAssertTrue(Fraction(0.1, denominator: 4).isZero)
    }

    func testMetricLengthsUseWholeMillimetersAndTwoDigitMeters() {
        XCTAssertEqual(format(.millimeters).length(72), "25 mm")
        XCTAssertEqual(format(.millimeters, .oneToN(100)).length(72), "2,540 mm")
        XCTAssertEqual(format(.millimeters, .oneToN(100)).length(72, units: false), "2,540")
        XCTAssertEqual(format(.meters, .oneToN(100)).length(72), "2.54 m")
        XCTAssertEqual(format(.meters, .oneToN(100)).length(100), "3.53 m")
        XCTAssertEqual(format(.meters, .oneToN(100)).length(100, units: false), "3.53")
    }

    func testFeetAndInches() {
        XCTAssertEqual(format(.feet).length(150.25 * 72), "12'-6 1/4\"")
        XCTAssertEqual(format(.feet).length(144 * 72), "12'")
        XCTAssertEqual(format(.feet).length(6.25 * 72), "6 1/4\"")
        XCTAssertEqual(format(.feet).length(143.99 * 72), "12'")
        XCTAssertEqual(format(.feet).length(0.01 * 72), "0\"")
        XCTAssertEqual(format(.feet, precision: 1).length(150.4 * 72), "12'-6\"")
        XCTAssertEqual(format(.feet, .oneToN(48)).length(0.25 * 72 * 12.5), "12'-6\"")
    }

    func testShoelaceAreaAndOpenPerimeter() {
        let triangle = [CGPoint(x: 100, y: 100), CGPoint(x: 300, y: 100), CGPoint(x: 300, y: 300)]
        XCTAssertEqual(PolyMeasureAnnotation.area(triangle), 20000)
        XCTAssertEqual(PolyMeasureAnnotation.area(triangle.reversed()), 20000)
        XCTAssertEqual(PolyMeasureAnnotation.perimeter(triangle), 400)
        XCTAssertEqual(PolyMeasureAnnotation.perimeter(triangle + [triangle[0]]), 400 + 200 * 2.squareRoot(), accuracy: 1e-9)
    }

    func testParsingLengths() throws {
        XCTAssertEqual(format(.feet).inches(from: "12'-6 1/2\""), 150.5)
        XCTAssertEqual(format(.feet).inches(from: "12' 6\""), 150)
        XCTAssertEqual(format(.feet).inches(from: "12'"), 144)
        XCTAssertEqual(format(.feet).inches(from: "6 1/2\""), 6.5)
        XCTAssertEqual(format(.feet).inches(from: "16.5"), 198)
        XCTAssertEqual(format(.inches).inches(from: "1/4"), 0.25)
        XCTAssertNil(format(.feet).inches(from: "abc"))
        XCTAssertEqual(try XCTUnwrap(format(.millimeters).inches(from: "1,270 mm")), 50, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(format(.meters).inches(from: "2.54")), 100, accuracy: 1e-9)
    }

    func testCalibrationMath() {
        let metric = MeasureScale.calibrated(points: 72, inches: 100, metric: true)
        XCTAssertEqual(metric.factor, 100, accuracy: 1e-9)
        XCTAssertEqual(format(.millimeters, metric).scaleText, "1:100")

        let imperial = MeasureScale.calibrated(points: 18, inches: 150.3, metric: false)
        guard case let .imperial(paper, real, factor) = imperial else { return XCTFail("expected imperial scale") }
        XCTAssertEqual(paper, 0.25)
        XCTAssertEqual(real, 150.3125)
        XCTAssertEqual(factor, 150.3 * 72 / 18, accuracy: 1e-9)
        XCTAssertEqual(format(.feet, imperial).scaleText, "1/4\" = 12'-6 5/16\"")
    }
}
