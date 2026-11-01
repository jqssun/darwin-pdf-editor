import Foundation

struct ContentOp: Equatable {
    let name: String
    let operands: [PDFValue]
    let range: Range<Int>
}

enum ContentStream {
    static func ops(_ data: Data) throws -> [ContentOp] {
        let bytes = [UInt8](data)
        var lexer = PDFLexer(bytes)
        var out: [ContentOp] = []
        var operands: [PDFValue] = []
        var start: Int?
        while let (token, range) = try lexer.next() {
            if start == nil { start = range.lowerBound }
            guard case let .keyword(word) = token else {
                try operands.append(lexer.value(from: token))
                continue
            }
            switch word {
            case "true", "false", "null":
                try operands.append(lexer.value(from: token))
                continue
            case "BI":
                let (dict, end) = try _inlineImage(&lexer)
                out.append(ContentOp(name: "BI", operands: [.dict(dict)], range: range.lowerBound ..< end))
            default:
                out.append(ContentOp(name: word, operands: operands, range: start! ..< range.upperBound))
            }
            operands = []
            start = nil
        }
        return out
    }

    private static func _inlineImage(_ lexer: inout PDFLexer) throws -> ([String: PDFValue], Int) {
        var dict: [String: PDFValue] = [:]
        while true {
            guard let (token, _) = try lexer.next() else { throw PDFLexer.Failure() }
            if token == .keyword("ID") { break }
            guard case let .name(key) = token, let (next, _) = try lexer.next() else { throw PDFLexer.Failure() }
            dict[key] = try lexer.value(from: next)
        }
        let bytes = lexer.bytes
        let begin = lexer.pos + 1
        if let length = (dict["L"] ?? dict["Length"])?.int, begin + length <= bytes.count {
            var probe = PDFLexer(bytes, at: begin + length)
            if case let (.keyword("EI"), range)? = try? probe.next() {
                lexer.pos = range.upperBound
                return (dict, range.upperBound)
            }
        }
        var index = begin
        while index + 2 <= bytes.count {
            if bytes[index] == UInt8(ascii: "E"), bytes[index + 1] == UInt8(ascii: "I"), index > begin, PDFLexer.isWhite(bytes[index - 1]),
               index + 2 == bytes.count || PDFLexer.isWhite(bytes[index + 2])
            {
                lexer.pos = index + 2
                return (dict, index + 2)
            }
            index += 1
        }
        throw PDFLexer.Failure()
    }
}
