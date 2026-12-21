import Foundation

enum MeasureUnit: String, CaseIterable, Identifiable {
    case millimeters, meters, inches, feet

    var id: Self {
        self
    }

    var isMetric: Bool {
        self == .millimeters || self == .meters
    }

    var length: UnitLength {
        switch self {
        case .millimeters: .millimeters
        case .meters: .meters
        case .inches: .inches
        case .feet: .feet
        }
    }

    var area: UnitArea {
        switch self {
        case .millimeters: .squareMillimeters
        case .meters: .squareMeters
        case .inches: .squareInches
        case .feet: .squareFeet
        }
    }

    var symbol: String {
        switch self {
        case .millimeters: "mm"
        case .meters: "m"
        case .inches: "in"
        case .feet: "ft"
        }
    }

    init?(symbol: String) {
        guard let unit = Self.allCases.first(where: { $0.symbol == symbol }) else { return nil }
        self = unit
    }
}

enum MeasureStyle: Int, CaseIterable, Identifiable {
    case decimal, fractional

    var id: Self {
        self
    }
}

struct Fraction: Equatable {
    let negative: Bool
    let integer: UInt64
    let numerator: UInt64
    let denominator: UInt64

    init(_ value: Double, denominator: Int) {
        let base = UInt64(denominator)
        let magnitude = abs(value)
        var whole = magnitude.rounded(.down)
        let rest = magnitude - whole
        var count = UInt64(rest * Double(base))
        if rest - Double(count) / Double(base) >= 1 / Double(base) * 0.5 {
            count += 1
        }
        if count == base {
            whole += 1
            count = 0
        }
        let common = Self._gcd(count, base)
        negative = value < 0
        integer = UInt64(whole)
        numerator = count / common
        self.denominator = base / common
    }

    var isZero: Bool {
        integer == 0 && numerator == 0
    }

    var value: Double {
        (negative ? -1 : 1) * (Double(integer) + Double(numerator) / Double(denominator))
    }

    var text: String {
        var text = negative ? "-" : ""
        if integer != 0 || numerator == 0 { text += "\(integer)" }
        if integer != 0, numerator != 0 { text += " " }
        if numerator != 0 { text += "\(numerator)/\(denominator)" }
        return text
    }

    private static func _gcd(_ a: UInt64, _ b: UInt64) -> UInt64 {
        b == 0 ? a : _gcd(b, a % b)
    }
}

enum MeasureScale: Equatable {
    case oneToN(Double)
    case imperial(paper: Double, real: Double, factor: Double)
    case measured(Double)

    var factor: Double {
        switch self {
        case let .oneToN(n): n
        case let .imperial(_, _, factor): factor
        case let .measured(n): n
        }
    }

    static func calibrated(points: Double, inches: Double, metric: Bool) -> MeasureScale {
        if metric {
            return .oneToN(inches * 25.4 / (points / 72 * 25.4))
        }
        let feet = inches / 12
        let whole = feet.rounded(.down)
        let rest = Fraction((feet - whole) * 12, denominator: 32).value
        return .imperial(paper: Fraction(points / 72, denominator: 32).value, real: whole * 12 + rest, factor: feet * 12 * 72 / points)
    }
}

struct MeasureFormat: Equatable {
    static let precisions = 1 ... Int(Int32.max)

    var scale: MeasureScale?
    var unit: MeasureUnit
    var style: MeasureStyle
    var precision: Int

    var factor: Double {
        scale?.factor ?? 1
    }

    func length(_ points: Double, units: Bool = true) -> String {
        let inches = points * factor / 72
        guard unit.isMetric else {
            return Self.imperial(inches, unit: unit, style: style, precision: precision, skipZeroFeet: true)
        }
        return _text(Measurement(value: inches, unit: UnitLength.inches).converted(to: unit.length), units: units)
    }

    func area(_ points: Double) -> String {
        let side = (points * factor * factor).squareRoot() / 72
        let value = if unit.isMetric {
            Measurement(value: (side * 25.4) * (side * 25.4), unit: UnitArea.squareMillimeters).converted(to: unit.area)
        } else {
            Measurement(value: side * side, unit: UnitArea.squareInches).converted(to: unit.area)
        }
        return _text(value)
    }

    var scaleText: String {
        guard scale != nil else { return "1:1" }
        let (numerator, denominator) = scaleParts
        return unit.isMetric ? "\(numerator):\(denominator)" : "\(numerator) = \(denominator)"
    }

    var scaleParts: (String, String) {
        switch (scale, unit.isMetric) {
        case let (.oneToN(n), true):
            return ("1", _fraction(n) ?? String(format: "%g", n))
        case let (.imperial(paper, real, _), false):
            let feet = (real / 12).rounded(.down)
            return ("\(Fraction(paper, denominator: 32).text)\"", "\(UInt64(feet))'-\(Fraction(real - feet * 12, denominator: 32).text)\"")
        case (_, true):
            return ("1", _fraction(factor) ?? Self.decimal(factor))
        case (_, false):
            return ("1\"", Self.imperial(factor, unit: .feet, style: .fractional, precision: 32, skipZeroFeet: false))
        }
    }

    func inches(from text: String) -> Double? {
        guard unit.isMetric else { return Self._imperialInches(text, bare: unit) }
        guard let value = Self._number(text), value > 0 else { return nil }
        return Measurement(value: value, unit: unit.length).converted(to: .inches).value
    }

    func manualScale(numerator: String, denominator: String) -> MeasureScale? {
        if unit.isMetric {
            guard let paper = Self._number(numerator), let real = Self._number(denominator), paper > 0, real > 0 else { return nil }
            return .oneToN(real / paper)
        }
        guard let paper = Self._imperialInches(numerator, bare: .inches),
              let real = Self._imperialInches(denominator, bare: .feet), paper > 0, real > 0 else { return nil }
        return .imperial(paper: paper, real: real, factor: real / paper)
    }

    static func imperial(_ inches: Double, unit: MeasureUnit, style: MeasureStyle, precision: Int, skipZeroFeet: Bool) -> String {
        guard unit == .feet else { return _inches(inches, style: style, precision: precision) }
        let feet = inches / 12
        guard style == .fractional else { return decimal(feet) + "'" }
        var whole = feet.rounded(.down)
        var rest = (feet - whole) * 12
        let fraction = Fraction(rest, denominator: precision)
        if fraction.isZero {
            rest = 0
        } else if fraction.integer >= 12 {
            whole += Double(fraction.integer / 12)
            rest = whole >= feet ? 0 : (feet - whole) * 12
        }
        var text = ""
        if whole != 0 || !skipZeroFeet {
            text = "\(UInt64(whole))'"
            if whole != 0, abs(rest) < .ulpOfOne { return text }
            text += "-"
        }
        return text + _inches(rest, style: style, precision: precision)
    }

    static func decimal(_ value: Double) -> String {
        _numbers(Locale(identifier: "en_US"), digits: 2).string(from: NSNumber(value: value)) ?? ""
    }

    private static func _inches(_ value: Double, style: MeasureStyle, precision: Int) -> String {
        (style == .decimal ? decimal(value) : Fraction(value, denominator: precision).text) + "\""
    }

    private func _fraction(_ value: Double) -> String? {
        style == .fractional ? Fraction(value, denominator: precision).text : nil
    }

    private func _text(_ value: Measurement<some Unit>, units: Bool = true) -> String {
        let text = Self._formatter(unit).string(from: value)
        let end = text.lastIndex(where: { $0.isASCII && $0.isNumber }).map(text.index(after:)) ?? text.endIndex
        let number = _fraction(value.value) ?? String(text[..<end])
        return units ? number + text[end...] : number
    }

    private static func _formatter(_ unit: MeasureUnit) -> MeasurementFormatter {
        let locale = Locale(identifier: unit.isMetric ? "en_JP" : "en_US")
        let formatter = MeasurementFormatter()
        formatter.locale = locale
        formatter.unitOptions = .providedUnit
        formatter.unitStyle = .medium
        formatter.numberFormatter = _numbers(locale, digits: unit == .millimeters ? 0 : 2)
        return formatter
    }

    private static func _numbers(_ locale: Locale, digits: Int) -> NumberFormatter {
        let numbers = NumberFormatter()
        numbers.locale = locale
        numbers.numberStyle = .decimal
        numbers.roundingMode = .halfUp
        numbers.maximumFractionDigits = digits
        return numbers
    }

    private static func _scanner(_ text: String) -> Scanner {
        let scanner = Scanner(string: text.replacingOccurrences(of: ",", with: ""))
        scanner.charactersToBeSkipped = .whitespaces
        return scanner
    }

    private static func _imperialInches(_ text: String, bare: MeasureUnit) -> Double? {
        let scanner = _scanner(text)
        guard let first = _number(scanner) else { return nil }
        var inches: Double
        if scanner.scanString("'") != nil {
            inches = first * 12
            _ = scanner.scanString("-")
            if !scanner.isAtEnd {
                guard let rest = _number(scanner) else { return nil }
                inches += rest
                _ = scanner.scanString("\"")
            }
        } else if scanner.scanString("\"") != nil {
            inches = first
        } else {
            inches = bare == .feet ? first * 12 : first
        }
        return scanner.isAtEnd ? inches : nil
    }

    private static func _number(_ text: String) -> Double? {
        _number(_scanner(text))
    }

    private static func _number(_ scanner: Scanner) -> Double? {
        guard let whole = scanner.scanDouble() else { return nil }
        if scanner.scanString("/") != nil {
            guard let den = scanner.scanDouble(), den != 0 else { return nil }
            return whole / den
        }
        let mark = scanner.currentIndex
        if let num = scanner.scanInt(), scanner.scanString("/") != nil, let den = scanner.scanInt(), den != 0 {
            return whole + Double(num) / Double(den)
        }
        scanner.currentIndex = mark
        return whole
    }
}

extension MeasureFormat {
    private enum Key {
        static let unit = "PDFEditor.measure.unit"
        static let style = "PDFEditor.measure.style"
        static let precision = "PDFEditor.measure.precision"
    }

    static var lastUsed: MeasureFormat {
        let defaults = UserDefaults.standard
        let metric = !Locale.current.isUS
        return MeasureFormat(
            unit: defaults.string(forKey: Key.unit).flatMap { MeasureUnit(rawValue: $0) } ?? (metric ? .millimeters : .feet),
            style: (defaults.object(forKey: Key.style) as? Int).flatMap { MeasureStyle(rawValue: $0) } ?? (metric ? .decimal : .fractional),
            precision: (defaults.object(forKey: Key.precision) as? Int).flatMap { precisions.contains($0) ? $0 : nil } ?? 4
        )
    }

    func remember() {
        let defaults = UserDefaults.standard
        defaults.set(unit.rawValue, forKey: Key.unit)
        defaults.set(style.rawValue, forKey: Key.style)
        defaults.set(precision, forKey: Key.precision)
    }
}

extension MeasureFormat {
    private static let inchesPerLabel: [String: Double] = [
        "mm": 1 / 25.4, "cm": 1 / 2.54, "m": 1 / 0.0254, "km": 1 / 0.0000254,
        "in": 1, "\"": 1, "ft": 12, "'": 12, "yd": 36, "mi": 63360
    ]

    var measure: PDFValue {
        let perUnit = Measurement(value: 1, unit: unit.length).converted(to: .inches).value
        let rounding: [String: PDFValue] = unit == .millimeters ? ["F": .name("R")] : ["D": .int(100)]
        let display: [String: PDFValue] = style == .fractional ? ["F": .name("F"), "D": .int(precision)] : rounding
        let compound = unit == .feet && style == .fractional
        let last = compound ? Self._number("in", 12, display) : Self._number(unit.symbol, 1, display)
        let distance = compound ? [Self._number("ft", 1), last] : [last]
        return .dict([
            "Type": .name("Measure"),
            "Subtype": .name("RL"),
            "R": .text(scaleText),
            "X": .array([Self._number(unit.symbol, factor / 72 / perUnit)]),
            "D": .array(distance),
            "A": .array([Self._number("sq \(unit.symbol)", 1, display)])
        ])
    }

    init?(_ measure: PDFValue, in store: PDFObjects) {
        let info = store.dict(measure)
        let x = store.dict(store.array(info["X"]).first)
        let d = store.array(info["D"]).map { store.dict($0) }
        let label = store.resolve(d.first?["U"] ?? x["U"]).text?.trimmingCharacters(in: .whitespaces) ?? ""
        guard let cx = store.resolve(x["C"]).number, let inches = Self.inchesPerLabel[label] else { return nil }
        let factor = cx * (d.first.flatMap { store.resolve($0["C"]).number } ?? 1) * inches * 72
        guard factor > 0 else { return nil }
        self = .lastUsed
        unit = MeasureUnit(symbol: label) ?? unit
        scale = Self._scale(ratio: store.resolve(info["R"]).text ?? "", factor: factor)
        if let last = d.last {
            style = store.resolve(last["F"]).name == "F" ? .fractional : .decimal
            if style == .fractional, let den = store.resolve(last["D"]).int, Self.precisions.contains(den) { precision = den }
        }
    }

    private static func _number(_ label: String, _ factor: Double, _ extra: [String: PDFValue] = [:]) -> PDFValue {
        .dict(extra.merging(["U": .text(label), "C": .real(factor)]) { $1 })
    }

    private static func _scale(ratio: String, factor: Double) -> MeasureScale {
        if ratio.hasPrefix("1:"), let n = _number(String(ratio.dropFirst(2))), abs(n - factor) <= factor * 1e-6 {
            return .oneToN(n)
        }
        let parts = ratio.components(separatedBy: " = ")
        if parts.count == 2, let paper = _imperialInches(parts[0], bare: .inches), let real = _imperialInches(parts[1], bare: .feet) {
            let imperial = MeasureScale.imperial(paper: paper, real: real, factor: factor)
            if MeasureFormat(scale: imperial, unit: .feet, style: .fractional, precision: 32).scaleText == ratio { return imperial }
        }
        return .measured(factor)
    }
}
