import Foundation
import Security

struct SignatureCheck: Equatable {
    let field: String
    let signer: String?
    let date: Date?
    let intact: Bool
    let trusted: Bool
    let complete: Bool
}

enum DigitalSignature {
    struct Failure: LocalizedError {
        let errorDescription: String?
    }

    struct Pending {
        let field: Int
        let sig: Int
        let marker: Data
        let identity: SecIdentity
    }

    private static let placeholder = "[0 9999999999 9999999999 9999999999]"

    static func dictionary(for field: Field, identity: SecIdentity, date: Date, marker: Data) -> [String: PDFValue] {
        var cert: SecCertificate?
        SecIdentityCopyCertificate(identity, &cert)
        let capacity = 8192 + 4 * (cert.map { (SecCertificateCopyData($0) as Data).count } ?? 2048)
        var info: [String: PDFValue] = [
            "Type": .name("Sig"),
            "Filter": .name("Adobe.PPKLite"),
            "SubFilter": .name("adbe.pkcs7.detached"),
            "ByteRange": .array([.int(0), .int(9_999_999_999), .int(9_999_999_999), .int(9_999_999_999)]),
            "Contents": .string(marker + Data(count: capacity - marker.count)),
            "M": PDFDate.value(date)
        ]
        let store = field.store
        let lock = field.lock
        if !lock.isEmpty, let root = store.root {
            var params: [String: PDFValue] = [
                "Type": .name("TransformParams"),
                "Action": store.resolve(lock["Action"] ?? .name("All")),
                "V": .name("1.2")
            ]
            params["Fields"] = lock["Fields"].map { .array(store.array($0).map { store.resolve($0) }) }
            info["Reference"] = .array([.dict([
                "Type": .name("SigRef"), "TransformMethod": .name("FieldMDP"), "TransformParams": .dict(params), "Data": root,
                "DigestMethod": .name("SHA256")
            ])])
        }
        return info
    }

    static func sign(_ data: Data, _ pending: Pending) throws -> Data {
        var out = data
        let tag = Data(("<" + pending.marker.map { String(format: "%02X", $0) }.joined()).utf8)
        guard let open = out.range(of: tag, options: .backwards),
              let slot = out.range(of: Data(placeholder.utf8), options: .backwards, in: max(0, open.lowerBound - 4096) ..< open.lowerBound),
              let close = out[open.upperBound...].firstIndex(of: UInt8(ascii: ">"))
        else { throw Failure(errorDescription: String(localized: "Signature placeholder not found.")) }
        let start = open.lowerBound, end = close + 1
        var range = "[0 \(start) \(end) \(out.count - end)"
        range += String(repeating: " ", count: placeholder.count - range.count - 1) + "]"
        out.replaceSubrange(slot, with: Data(range.utf8))
        var pos = 0
        let der = try _element([UInt8](_cms(out[..<start] + out[end...], identity: pending.identity)), at: &pos)
        guard der.count * 2 <= end - start - 2
        else { throw Failure(errorDescription: String(localized: "Signature is too large for its reserved space.")) }
        let hex = der.map { String(format: "%02X", $0) }.joined()
        out.replaceSubrange(start + 1 ..< start + 1 + hex.utf8.count, with: Data(hex.utf8))
        return out
    }

    static func checks(in doc: Doc) -> [SignatureCheck] {
        guard let bytes = doc.store.reader?.bytes else { return [] }
        let data = Data(bytes)
        let store = doc.store
        return doc.fields.filter { $0.type == "Sig" }.compactMap { field in
            guard let sig = field.value?.dict,
                  let range = store.resolve(sig["ByteRange"]).array?.compactMap({ store.resolve($0).int }), range.count == 4,
                  let contents = store.resolve(sig["Contents"]).data else { return nil }
            return _check(field.name, contents: contents, range: range, in: data)
        }
    }

    private static func _cms(_ content: Data, identity: SecIdentity) throws -> Data {
        var encoder: CMSEncoder?
        var out: CFData?
        let status = content.withUnsafeBytes { bytes -> OSStatus in
            guard CMSEncoderCreate(&encoder) == errSecSuccess, let encoder else { return errSecParam }
            for step in [
                CMSEncoderAddSigners(encoder, identity),
                CMSEncoderSetHasDetachedContent(encoder, true),
                CMSEncoderSetSignerAlgorithm(encoder, kCMSEncoderDigestAlgorithmSHA256),
                CMSEncoderAddSignedAttributes(encoder, .attrSigningTime),
                CMSEncoderSetCertificateChainMode(encoder, .chain),
                CMSEncoderUpdateContent(encoder, bytes.baseAddress!, bytes.count)
            ] where step != errSecSuccess {
                return step
            }
            return CMSEncoderCopyEncodedContent(encoder, &out)
        }
        guard status == errSecSuccess, let out else {
            throw Failure(errorDescription: SecCopyErrorMessageString(status, nil) as String?)
        }
        return out as Data
    }

    private static func _element(_ bytes: [UInt8], at pos: inout Int) -> [UInt8] {
        let start = pos
        pos += 1
        if bytes[start] & 0x1F == 0x1F {
            while bytes[pos] & 0x80 != 0 {
                pos += 1
            }
            pos += 1
        }
        let tag = bytes[start ..< pos]
        let first = Int(bytes[pos])
        pos += 1
        var body: [UInt8] = []
        if first == 0x80 {
            while bytes[pos] != 0 || bytes[pos + 1] != 0 {
                body += _element(bytes, at: &pos)
            }
            pos += 2
        } else {
            let count = first & 0x80 == 0 ? 0 : first & 0x7F
            let length = first & 0x80 == 0 ? first : bytes[pos ..< pos + count].reduce(0) { $0 << 8 | Int($1) }
            pos += count
            let end = pos + length
            if tag.first! & 0x20 == 0 {
                body = Array(bytes[pos ..< end])
                pos = end
            }
            while pos < end {
                body += _element(bytes, at: &pos)
            }
        }
        var length = body.count < 0x80 ? [UInt8(body.count)] : []
        if length.isEmpty {
            var rest = body.count
            while rest > 0 {
                length.insert(UInt8(rest & 0xFF), at: 0)
                rest >>= 8
            }
            length.insert(0x80 | UInt8(length.count), at: 0)
        }
        return Array(tag) + length + body
    }

    private static func _check(_ field: String, contents: Data, range: [Int], in data: Data) -> SignatureCheck? {
        let (a, b, c, d) = (range[0], range[1], range[2], range[3])
        guard a == 0, b > 0, c > b, d >= 0, c + d <= data.count else { return nil }
        var decoder: CMSDecoder?
        guard CMSDecoderCreate(&decoder) == errSecSuccess, let decoder else { return nil }
        let content = data[..<b] + data[c ..< c + d]
        contents.withUnsafeBytes { _ = CMSDecoderUpdateMessage(decoder, $0.baseAddress!, contents.count) }
        CMSDecoderSetDetachedContent(decoder, content as CFData)
        guard CMSDecoderFinalizeMessage(decoder) == errSecSuccess else {
            return SignatureCheck(field: field, signer: nil, date: nil, intact: false, trusted: false, complete: false)
        }
        var status = CMSSignerStatus.unsigned
        var trust: SecTrust?
        CMSDecoderCopySignerStatus(decoder, 0, SecPolicyCreateBasicX509(), false, &status, &trust, nil)
        var cert: SecCertificate?
        CMSDecoderCopySignerCert(decoder, 0, &cert)
        var time = CFAbsoluteTime()
        let dated = CMSDecoderCopySignerSigningTime(decoder, 0, &time) == errSecSuccess
        let tail = data[(c + d)...]
        return SignatureCheck(
            field: field,
            signer: cert.flatMap { SecCertificateCopySubjectSummary($0) as String? },
            date: dated ? Date(timeIntervalSinceReferenceDate: time) : nil,
            intact: status == .valid,
            trusted: trust.map { SecTrustEvaluateWithError($0, nil) } ?? false,
            complete: tail.allSatisfy(PDFLexer.isWhite)
        )
    }
}
