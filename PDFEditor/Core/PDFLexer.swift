import Foundation

struct PDFLexer {
    enum Token: Equatable {
        case number(Double, isInt: Bool)
        case string(Data)
        case name(String)
        case keyword(String)
        case arrayOpen, arrayClose, dictOpen, dictClose
    }

    struct Failure: Error {}

    static let nesting = 64

    let bytes: Data
    var pos: Int

    init(_ bytes: Data, at pos: Int = 0) {
        self.bytes = bytes.rebased
        self.pos = pos
    }

    private static let _kinds: [UInt8] = {
        var kinds = [UInt8](repeating: 0, count: 256)
        for byte in [0x00, 0x09, 0x0A, 0x0C, 0x0D, 0x20] {
            kinds[byte] = 1
        }
        for byte in "()<>[]{}/%".utf8 {
            kinds[Int(byte)] = 2
        }
        return kinds
    }()

    static func isWhite(_ byte: UInt8) -> Bool {
        _kinds[Int(byte)] == 1
    }

    static func isDelimiter(_ byte: UInt8) -> Bool {
        _kinds[Int(byte)] == 2
    }

    static func isRegular(_ byte: UInt8) -> Bool {
        _kinds[Int(byte)] == 0
    }

    mutating func skipWhite() {
        while pos < bytes.count {
            let byte = bytes[pos]
            if Self.isWhite(byte) {
                pos += 1
            } else if byte == UInt8(ascii: "%") {
                while pos < bytes.count, bytes[pos] != 0x0A, bytes[pos] != 0x0D {
                    pos += 1
                }
            } else {
                return
            }
        }
    }

    mutating func next() throws -> (token: Token, range: Range<Int>)? {
        skipWhite()
        guard pos < bytes.count else { return nil }
        let start = pos
        let byte = bytes[pos]
        let token: Token
        switch byte {
        case UInt8(ascii: "("):
            token = try .string(_literal())
        case UInt8(ascii: "<"):
            if pos + 1 < bytes.count, bytes[pos + 1] == UInt8(ascii: "<") {
                pos += 2
                token = .dictOpen
            } else {
                token = .string(_hex())
            }
        case UInt8(ascii: ">"):
            guard pos + 1 < bytes.count, bytes[pos + 1] == UInt8(ascii: ">") else { throw Failure() }
            pos += 2
            token = .dictClose
        case UInt8(ascii: "["):
            pos += 1
            token = .arrayOpen
        case UInt8(ascii: "]"):
            pos += 1
            token = .arrayClose
        case UInt8(ascii: "/"):
            token = .name(_name())
        case UInt8(ascii: "{"), UInt8(ascii: "}"), UInt8(ascii: ")"):
            pos += 1
            token = .keyword(String(UnicodeScalar(byte)))
        default:
            while pos < bytes.count, Self.isRegular(bytes[pos]) {
                pos += 1
            }
            let word = bytes[start ..< pos]
            token = Self._number(word) ?? .keyword(String(decoding: word, as: UTF8.self))
        }
        return (token, start ..< pos)
    }

    mutating func value() throws -> PDFValue? {
        guard let (token, _) = try next() else { return nil }
        return try value(from: token)
    }

    mutating func value(from token: Token) throws -> PDFValue {
        try _value(from: token, depth: 0)
    }

    private mutating func _value(from token: Token, depth: Int) throws -> PDFValue {
        switch token {
        case let .number(number, isInt):
            guard isInt else { return .real(number) }
            guard let int = Int(exactly: number) else { return .real(number) }
            let saved = pos
            if case let (.number(gen, true), _)? = try? next(), case (.keyword("R"), _)? = try? next(), let gen = Int(exactly: gen) {
                return .ref(int, gen)
            }
            pos = saved
            return .int(int)
        case let .string(data): return .string(data)
        case let .name(name): return .name(name)
        case .arrayOpen:
            guard depth < Self.nesting else { throw Failure() }
            var items: [PDFValue] = []
            while true {
                guard let (inner, _) = try next() else { throw Failure() }
                if inner == .arrayClose { break }
                try items.append(_value(from: inner, depth: depth + 1))
            }
            return .array(items)
        case .dictOpen:
            guard depth < Self.nesting else { throw Failure() }
            var entries: [String: PDFValue] = [:]
            while true {
                guard let (inner, _) = try next() else { throw Failure() }
                if inner == .dictClose { break }
                guard case let .name(key) = inner, let (next, _) = try next() else { throw Failure() }
                if next == .dictClose { break }
                entries[key] = try _value(from: next, depth: depth + 1)
            }
            return .dict(entries)
        case let .keyword(word):
            switch word {
            case "true": return .bool(true)
            case "false": return .bool(false)
            case "null": return .null
            default: throw Failure()
            }
        case .arrayClose, .dictClose:
            throw Failure()
        }
    }

    private static func _number(_ word: Data) -> Token? {
        let digit = { (byte: UInt8) in (0x30 ... 0x39).contains(byte) }
        let sign = { (byte: UInt8) in byte == UInt8(ascii: "+") || byte == UInt8(ascii: "-") }
        guard let first = word.first, word.allSatisfy({ digit($0) || sign($0) || $0 == UInt8(ascii: ".") }) else { return nil }
        let digits = sign(first) ? word.dropFirst() : word
        if (1 ... 15).contains(digits.count), digits.allSatisfy(digit) {
            let int = digits.reduce(0) { $0 * 10 + Int($1 - 0x30) }
            return .number(Double(first == UInt8(ascii: "-") ? -int : int), isInt: true)
        }
        let text = String(decoding: word, as: UTF8.self)
        if let int = Int(text), abs(int) < 1 << 52 { return .number(Double(int), isInt: true) }
        let real = Double(text) ?? Double(text.replacingOccurrences(of: "--", with: "-")) ?? 0
        return .number(real.isFinite ? real : 0, isInt: false)
    }

    private mutating func _name() -> String {
        pos += 1
        var out: [UInt8] = []
        while pos < bytes.count, Self.isRegular(bytes[pos]) {
            if bytes[pos] == UInt8(ascii: "#"), pos + 2 < bytes.count,
               let value = UInt8(String(decoding: bytes[pos + 1 ... pos + 2], as: UTF8.self), radix: 16)
            {
                out.append(value)
                pos += 3
            } else {
                out.append(bytes[pos])
                pos += 1
            }
        }
        return String(bytes: out, encoding: .isoLatin1) ?? ""
    }

    private mutating func _hex() -> Data {
        pos += 1
        var out = Data()
        var high: UInt8?
        while pos < bytes.count, bytes[pos] != UInt8(ascii: ">") {
            if let digit = Self._hexDigit(bytes[pos]) {
                if let value = high {
                    out.append(value << 4 | digit)
                    high = nil
                } else {
                    high = digit
                }
            }
            pos += 1
        }
        if let high { out.append(high << 4) }
        pos += 1
        return out
    }

    private static func _hexDigit(_ byte: UInt8) -> UInt8? {
        switch byte {
        case 0x30 ... 0x39: byte - 0x30
        case 0x41 ... 0x46: byte - 0x37
        case 0x61 ... 0x66: byte - 0x57
        default: nil
        }
    }

    private mutating func _literal() throws -> Data {
        pos += 1
        var out = Data()
        var depth = 1
        while pos < bytes.count {
            let byte = bytes[pos]
            pos += 1
            switch byte {
            case UInt8(ascii: "("):
                depth += 1
                out.append(byte)
            case UInt8(ascii: ")"):
                depth -= 1
                if depth == 0 { return out }
                out.append(byte)
            case UInt8(ascii: "\\"):
                guard pos < bytes.count else { break }
                let escaped = bytes[pos]
                pos += 1
                switch escaped {
                case UInt8(ascii: "n"): out.append(0x0A)
                case UInt8(ascii: "r"): out.append(0x0D)
                case UInt8(ascii: "t"): out.append(0x09)
                case UInt8(ascii: "b"): out.append(0x08)
                case UInt8(ascii: "f"): out.append(0x0C)
                case 0x0D:
                    if pos < bytes.count, bytes[pos] == 0x0A { pos += 1 }
                case 0x0A:
                    break
                case 0x30 ... 0x37:
                    var value = Int(escaped - 0x30)
                    for _ in 0 ..< 2 where pos < bytes.count && (0x30 ... 0x37).contains(bytes[pos]) {
                        value = value * 8 + Int(bytes[pos] - 0x30)
                        pos += 1
                    }
                    out.append(UInt8(truncatingIfNeeded: value))
                default:
                    out.append(escaped)
                }
            case 0x0D:
                if pos < bytes.count, bytes[pos] == 0x0A { pos += 1 }
                out.append(0x0A)
            default:
                out.append(byte)
            }
        }
        throw Failure()
    }
}

extension Data {
    var rebased: Data {
        startIndex == 0 ? self : Data(self)
    }
}
