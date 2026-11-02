import CoreGraphics
import Foundation

protocol PDFObjects: AnyObject {
    func object(_ num: Int) -> PDFValue?
}

extension PDFObjects {
    func resolve(_ value: PDFValue?) -> PDFValue {
        var current = value ?? .null
        var hops = 0
        while case let .ref(num, _) = current, hops < 32 {
            current = object(num) ?? .null
            hops += 1
        }
        return current
    }

    func dict(_ value: PDFValue?) -> [String: PDFValue] {
        resolve(value).dict ?? [:]
    }

    func array(_ value: PDFValue?) -> [PDFValue] {
        resolve(value).array ?? []
    }

    func decoded(_ value: PDFValue?) throws -> Data {
        guard case let .stream(info, raw) = resolve(value) else { throw PDFFilter.Unsupported() }
        let filter = resolve(info["Filter"])
        let filters = (filter.array ?? [filter]).compactMap { resolve($0).name }
        let parm = resolve(info["DecodeParms"])
        let parms = (parm.array ?? [parm]).map { dict($0) }
        return try PDFFilter.decode(raw, filters: filters, parms: parms)
    }

    func lookup(_ value: PDFValue?, _ path: String...) -> PDFValue {
        path.reduce(resolve(value)) { resolve($0[$1]) }
    }
}
