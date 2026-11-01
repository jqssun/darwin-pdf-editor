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

    func testFractionalInchesAtEveryPrecision() {
        let expected = [1: "13\"", 2: "12 1/2\"", 4: "12 3/4\"", 8: "12 3/4\"", 16: "12 11/16\"", 32: "12 11/16\""]
        for precision in MeasureFormat.precisions {
            XCTAssertEqual(format(.inches, precision: precision).length(12.7 * 72), expected[precision], "precision 1/\(precision)")
        }
        XCTAssertEqual(format(.inches, precision: 4).length(12.3 * 72), "12 1/4\"")
        XCTAssertEqual(format(.inches, precision: 32).length(72.0 / 32), "1/32\"")
    }

    func testDecimalImperialLengths() {
        XCTAssertEqual(format(.inches, style: .decimal).length(12.25 * 72), "12.25\"")
        XCTAssertEqual(format(.feet, style: .decimal).length(198 * 72), "16.5'")
        XCTAssertEqual(format(.feet, style: .decimal).length(14814 * 72), "1,234.5'")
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

    func testAreas() {
        let square = 72.0 * 72
        XCTAssertEqual(format(.millimeters).area(square), "645 mm²")
        XCTAssertEqual(format(.millimeters, .oneToN(100)).area(square), "6,451,600 mm²")
        XCTAssertEqual(format(.meters, .oneToN(100)).area(square), "6.45 m²")
        XCTAssertEqual(format(.inches).area(square), "1 in²")
        XCTAssertEqual(format(.feet, .oneToN(12)).area(square), "1 sq ft")
        XCTAssertEqual(format(.feet, .oneToN(12)).area(square * 123.456), "123.46 sq ft")
    }

    func testShoelaceAreaAndOpenPerimeter() {
        let triangle = [CGPoint(x: 100, y: 100), CGPoint(x: 300, y: 100), CGPoint(x: 300, y: 300)]
        XCTAssertEqual(PolyMeasureAnnotation.area(triangle), 20000)
        XCTAssertEqual(PolyMeasureAnnotation.area(triangle.reversed()), 20000)
        XCTAssertEqual(PolyMeasureAnnotation.perimeter(triangle), 400)
        XCTAssertEqual(PolyMeasureAnnotation.perimeter(triangle + [triangle[0]]), 400 + 200 * 2.squareRoot(), accuracy: 1e-9)
    }

    func testScaleText() {
        XCTAssertEqual(format(.millimeters).scaleText, "1:1")
        XCTAssertEqual(format(.millimeters, .oneToN(100)).scaleText, "1:100")
        XCTAssertEqual(format(.meters, .oneToN(98.4252)).scaleText, "1:98.4252")
        XCTAssertEqual(format(.millimeters, .measured(98.4252)).scaleText, "1:98.43")
        XCTAssertEqual(format(.millimeters, .imperial(paper: 0.25, real: 12, factor: 48)).scaleText, "1:48")
        XCTAssertEqual(format(.feet, .imperial(paper: 0.25, real: 12, factor: 48)).scaleText, "1/4\" = 1'-0\"")
        XCTAssertEqual(format(.feet, .imperial(paper: 0.125, real: 150.5, factor: 1204)).scaleText, "1/8\" = 12'-6 1/2\"")
        XCTAssertEqual(format(.feet, .oneToN(100)).scaleText, "1\" = 8'-4\"")
        XCTAssertEqual(format(.inches, .oneToN(6)).scaleText, "1\" = 0'-6\"")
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

    func testManualScale() {
        XCTAssertEqual(format(.millimeters).manualScale(numerator: "1", denominator: "100"), .oneToN(100))
        XCTAssertEqual(format(.feet).manualScale(numerator: "1/4\"", denominator: "1'-0\""), .imperial(paper: 0.25, real: 12, factor: 48))
        XCTAssertNil(format(.millimeters).manualScale(numerator: "0", denominator: "100"))
    }

    func testMeasureDictionaryRecoversScaleAndUnit() throws {
        let cases: [MeasureFormat] = [
            format(.millimeters, .oneToN(100)),
            format(.meters, .oneToN(250)),
            format(.inches, .measured(3.5), style: .decimal),
            format(.feet, .imperial(paper: 0.25, real: 12, factor: 48)),
            format(.feet, .oneToN(96), style: .decimal)
        ]
        for original in cases {
            let recovered = try XCTUnwrap(MeasureFormat.recovered(from: original.measure))
            XCTAssertEqual(recovered.unit, original.unit)
            XCTAssertEqual(recovered.scale.factor, original.factor, accuracy: 1e-9)
            XCTAssertEqual(format(original.unit, recovered.scale).scaleText, original.scaleText)
        }
        XCTAssertEqual(MeasureFormat.recovered(from: cases[0].measure)?.scale, .oneToN(100))
        guard case .imperial(0.25, 12, _)? = MeasureFormat.recovered(from: cases[3].measure)?.scale
        else { return XCTFail("expected imperial") }
    }

    func testMeasureDictionaryFollowsISONumberFormats() throws {
        let measure = format(.feet, .oneToN(48), precision: 8).measure
        XCTAssertEqual(measure["/Type"] as? String, "/Measure")
        XCTAssertEqual(measure["/Subtype"] as? String, "/RL")
        XCTAssertEqual(measure["/R"] as? String, "1\" = 4'")
        let x = try XCTUnwrap((measure["/X"] as? [[String: Any]])?.first)
        XCTAssertEqual(x["/U"] as? String, "ft")
        XCTAssertEqual(try XCTUnwrap(x["/C"] as? Double), 48.0 / 72 / 12, accuracy: 1e-12)
        let d = try XCTUnwrap(measure["/D"] as? [[String: Any]])
        XCTAssertEqual(d.map { $0["/U"] as? String }, ["ft", "in"])
        XCTAssertEqual(d[1]["/C"] as? Int, 12)
        XCTAssertEqual(d[1]["/F"] as? String, "/F")
        XCTAssertEqual(d[1]["/D"] as? Int, 8)
    }
}
