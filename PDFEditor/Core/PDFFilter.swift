import Compression
import Foundation

enum PDFFilter {
    struct Unsupported: Error {}

    private static let _floor = 100 << 20
    private static let _ratio = 200

    static func decode(_ data: Data, filters: [String], parms: [[String: PDFValue]]) throws -> Data {
        let limit = max(_floor, data.count * _ratio)
        var out = data
        for (index, filter) in filters.enumerated() {
            let parm = index < parms.count ? parms[index] : [:]
            switch filter {
            case "FlateDecode", "Fl": out = try _predict(_inflate(out, limit: limit), parm)
            case "LZWDecode", "LZW": out = try _predict(_lzw(out, early: parm["EarlyChange"]?.int ?? 1, limit: limit), parm)
            case "ASCIIHexDecode", "AHx": out = _hex(out)
            case "ASCII85Decode", "A85": out = try _ascii85(out, limit: limit)
            case "RunLengthDecode", "RL": out = try _runLength(out, limit: limit)
            case "Crypt": break
            default: throw Unsupported()
            }
        }
        return out
    }

    private static func _inflate(_ data: Data, limit: Int) throws -> Data {
        var body = data
        if body.count > 2, body[body.startIndex] & 0x0F == 8, (Int(body[body.startIndex]) << 8 | Int(body[body.startIndex + 1])) % 31 == 0 {
            body = body.dropFirst(2)
        }
        let source = [UInt8](body)
        guard !source.isEmpty else { return Data() }
        var out = Data()
        let chunk = 1 << 16
        let target = UnsafeMutablePointer<UInt8>.allocate(capacity: chunk)
        defer { target.deallocate() }
        let stream = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        defer { stream.deallocate() }
        guard compression_stream_init(stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK
        else { throw Unsupported() }
        defer { compression_stream_destroy(stream) }
        let status = try source.withUnsafeBufferPointer { input -> compression_status in
            stream.pointee.src_ptr = input.baseAddress!
            stream.pointee.src_size = input.count
            while true {
                stream.pointee.dst_ptr = target
                stream.pointee.dst_size = chunk
                let status = compression_stream_process(stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                out.append(target, count: chunk - stream.pointee.dst_size)
                guard out.count <= limit else { throw Unsupported() }
                if status != COMPRESSION_STATUS_OK || (stream.pointee.src_size == 0 && stream.pointee.dst_size > 0) { return status }
            }
        }
        if status == COMPRESSION_STATUS_ERROR, out.isEmpty { throw Unsupported() }
        return out
    }

    static func deflate(_ data: Data) -> Data {
        var out = Data([0x78, 0x9C])
        out.append((try? (data as NSData).compressed(using: .zlib) as Data) ?? Data())
        let adler = data.withUnsafeBytes { raw in
            var a: UInt32 = 1, b: UInt32 = 0
            for chunk in stride(from: 0, to: raw.count, by: 5552) {
                for byte in raw[chunk ..< min(chunk + 5552, raw.count)] {
                    a += UInt32(byte)
                    b += a
                }
                a %= 65521
                b %= 65521
            }
            return b << 16 | a
        }
        out.append(contentsOf: [UInt8(adler >> 24), UInt8(adler >> 16 & 0xFF), UInt8(adler >> 8 & 0xFF), UInt8(adler & 0xFF)])
        return out
    }

    private static func _predict(_ data: Data, _ parm: [String: PDFValue]) throws -> Data {
        let predictor = parm["Predictor"]?.int ?? 1
        guard predictor > 1 else { return data }
        let colors = min(32, max(1, parm["Colors"]?.int ?? 1))
        let bits = min(16, max(1, parm["BitsPerComponent"]?.int ?? 8))
        let columns = min(1 << 24, max(1, parm["Columns"]?.int ?? 1))
        let pixel = max(1, colors * bits / 8)
        let row = (columns * colors * bits + 7) / 8
        let input = [UInt8](data)
        if predictor == 2 {
            guard bits == 8 else { throw Unsupported() }
            var out = input
            for start in stride(from: 0, to: out.count, by: row) {
                for index in stride(from: start + pixel, to: min(start + row, out.count), by: 1) {
                    out[index] = out[index] &+ out[index - pixel]
                }
            }
            return Data(out)
        }
        var out: [UInt8] = []
        out.reserveCapacity(input.count)
        var previous = [UInt8](repeating: 0, count: min(row, input.count))
        var pos = 0
        while pos < input.count {
            let kind = input[pos]
            var line = Array(input[pos + 1 ..< min(pos + 1 + row, input.count)])
            pos += row + 1
            for index in line.indices {
                let left = index >= pixel ? line[index - pixel] : 0
                let up = previous[index]
                let corner = index >= pixel ? previous[index - pixel] : 0
                switch kind {
                case 1: line[index] = line[index] &+ left
                case 2: line[index] = line[index] &+ up
                case 3: line[index] = line[index] &+ UInt8((Int(left) + Int(up)) / 2)
                case 4: line[index] = line[index] &+ _paeth(left, up, corner)
                default: break
                }
            }
            out += line
            previous = line
        }
        return Data(out)
    }

    private static func _paeth(_ a: UInt8, _ b: UInt8, _ c: UInt8) -> UInt8 {
        let p = Int(a) + Int(b) - Int(c)
        let pa = abs(p - Int(a)), pb = abs(p - Int(b)), pc = abs(p - Int(c))
        return pa <= pb && pa <= pc ? a : pb <= pc ? b : c
    }

    private static func _lzw(_ data: Data, early: Int, limit: Int) throws -> Data {
        var table: [[UInt8]] = (0 ..< 256).map { [UInt8($0)] } + [[], []]
        var out: [UInt8] = []
        var width = 9
        var buffer = 0, count = 0
        var last: [UInt8]?
        for byte in data {
            buffer = buffer << 8 | Int(byte)
            count += 8
            while count >= width {
                let code = buffer >> (count - width) & ((1 << width) - 1)
                count -= width
                switch code {
                case 256:
                    table.removeSubrange(258...)
                    width = 9
                    last = nil
                    continue
                case 257:
                    return Data(out)
                default:
                    let entry: [UInt8]
                    if code < table.count {
                        entry = table[code]
                    } else if let last, code == table.count {
                        entry = last + [last[0]]
                    } else {
                        return Data(out)
                    }
                    out += entry
                    guard out.count <= limit else { throw Unsupported() }
                    if let last { table.append(last + [entry[0]]) }
                    last = entry
                    if table.count + early >= 1 << width, width < 12 { width += 1 }
                }
            }
        }
        return Data(out)
    }

    private static func _hex(_ data: Data) -> Data {
        var out = Data()
        var high: UInt8?
        for byte in data {
            if byte == UInt8(ascii: ">") { break }
            guard let digit = _digit(byte) else { continue }
            if let value = high {
                out.append(value << 4 | digit)
                high = nil
            } else {
                high = digit
            }
        }
        if let high { out.append(high << 4) }
        return out
    }

    private static func _digit(_ byte: UInt8) -> UInt8? {
        switch byte {
        case 0x30 ... 0x39: byte - 0x30
        case 0x41 ... 0x46: byte - 0x37
        case 0x61 ... 0x66: byte - 0x57
        default: nil
        }
    }

    private static func _ascii85(_ data: Data, limit: Int) throws -> Data {
        var out = Data()
        var group: [UInt32] = []
        func flush(_ count: Int) {
            guard count > 1 else { return }
            let padded = group + [UInt32](repeating: 84, count: 5 - group.count)
            let value = padded.reduce(UInt32(0)) { $0 &* 85 &+ $1 }
            let bytes = [UInt8(value >> 24), UInt8(value >> 16 & 0xFF), UInt8(value >> 8 & 0xFF), UInt8(value & 0xFF)]
            out.append(contentsOf: bytes.prefix(count - 1))
        }
        for byte in data {
            if byte == UInt8(ascii: "~") { break }
            if byte == UInt8(ascii: "z"), group.isEmpty {
                out.append(contentsOf: [0, 0, 0, 0])
                guard out.count <= limit else { throw Unsupported() }
                continue
            }
            guard (0x21 ... 0x75).contains(byte) else { continue }
            group.append(UInt32(byte - 0x21))
            if group.count == 5 {
                flush(5)
                group = []
            }
        }
        flush(group.count)
        return out
    }

    private static func _runLength(_ data: Data, limit: Int) throws -> Data {
        let input = [UInt8](data)
        var out: [UInt8] = []
        var pos = 0
        while pos < input.count {
            let length = Int(input[pos])
            pos += 1
            if length == 128 { break }
            if length < 128 {
                out += input[pos ..< min(pos + length + 1, input.count)]
                pos += length + 1
            } else if pos < input.count {
                out += [UInt8](repeating: input[pos], count: 257 - length)
                pos += 1
            }
            guard out.count <= limit else { throw Unsupported() }
        }
        return Data(out)
    }
}
