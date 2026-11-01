import Foundation
import Security

struct SignatureField {
    let name: String
    let ref: Int
    let widgets: [Int]
    let value: Int?
    let lock: [String: PDFValue]?
}

struct TaggedAnnotation {
    let page: Int
    let annot: Int
    let value: String
}

struct SignatureCheck: Equatable {
    let field: String
    let signer: String?
    let date: Date?
    let intact: Bool
    let trusted: Bool
    let complete: Bool
}

extension PDFFileReader {
    var signatureFields: [SignatureField] {
        var out: [SignatureField] = []
        _collect(resolve(dict(dict(trailer["Root"])["AcroForm"])["Fields"]).array ?? [], prefix: "", type: nil, into: &out, depth: 0)
        return out
    }

    func annotations(tagged key: String) -> [TaggedAnnotation] {
        pageRefs.compactMap(\.self).flatMap { page in
            (resolve(dict(.ref(page, 0))["Annots"]).array ?? []).compactMap { item in
                guard case let .ref(num, _) = item, let value = resolve(dict(item)[key]).text else { return nil }
                return TaggedAnnotation(page: page, annot: num, value: value)
            }
        }
    }

    private func _collect(_ kids: [PDFValue], prefix: String, type: String?, into out: inout [SignatureField], depth: Int) {
        guard depth < 32 else { return }
        for kid in kids {
            guard case let .ref(num, _) = kid else { continue }
            let field = dict(kid)
            let name = resolve(field["T"]).text.map { prefix.isEmpty ? $0 : prefix + "." + $0 } ?? prefix
            let kind = resolve(field["FT"]).name ?? type
            let children = resolve(field["Kids"]).array ?? []
            if children.contains(where: { dict($0)["T"] != nil }) {
                _collect(children, prefix: name, type: kind, into: &out, depth: depth + 1)
                continue
            }
            guard kind == "Sig" else { continue }
            let widgets = children.isEmpty ? [num] : children.compactMap { if case let .ref(widget, _) = $0 { widget } else { nil } }
            let value = if case let .ref(sig, _)? = field["V"] { sig } else { Int?.none }
            out.append(SignatureField(name: name, ref: num, widgets: widgets, value: value, lock: resolve(field["Lock"]).dict))
        }
    }
}

enum DigitalSignature {
    struct Failure: LocalizedError {
        let errorDescription: String?
    }

    static let tag = "PDFEditorDigital"
    private static let placeholder = "[0 9999999999 9999999999 9999999999]"

    static func checks(in data: Data) -> [SignatureCheck] {
        guard data.range(of: Data("ByteRange".utf8)) != nil, let reader = try? PDFFileReader(data: data) else { return [] }
        return reader.signatureFields.compactMap { field in
            guard let sig = field.value.map({ reader.dict(.ref($0, 0)) }),
                  let range = sig["ByteRange"]?.array?.compactMap(\.int), range.count == 4,
                  let contents = sig["Contents"]?.data else { return nil }
            return _check(field.name, contents: contents, range: range, in: data)
        }
    }

    static func sign(_ data: Data, field name: String, identity: SecIdentity, date: Date) throws -> Data {
        let reader = try PDFFileReader(data: data)
        guard let field = reader.signatureFields.first(where: { $0.name == name && $0.value == nil }),
              case let .ref(root, _)? = reader.trailer["Root"]
        else { throw Failure(errorDescription: String(localized: "Signature field not found.")) }
        var cert: SecCertificate?
        SecIdentityCopyCertificate(identity, &cert)
        let capacity = 8192 + 4 * (cert.map { (SecCertificateCopyData($0) as Data).count } ?? 2048)
        var next = reader.nextNumber
        func number() -> Int {
            next += 1
            return next - 1
        }
        let stamps = reader.annotations(tagged: tag).filter { $0.value == name }
        var changes = _unstamp(stamps, reader: reader)
        func edit(_ num: Int, _ change: (inout [String: PDFValue]) -> Void) {
            var value = changes[num]?.dict ?? reader.dict(.ref(num, 0))
            change(&value)
            changes[num] = .dict(value)
        }

        let sig = number()
        var info: [String: PDFValue] = [
            "Type": .name("Sig"),
            "Filter": .name("Adobe.PPKLite"),
            "SubFilter": .name("adbe.pkcs7.detached"),
            "ByteRange": .array([.int(0), .int(9_999_999_999), .int(9_999_999_999), .int(9_999_999_999)]),
            "Contents": .string(Data(count: capacity)),
            "M": .string(Data(PDFDate.string(from: date).utf8))
        ]
        if let lock = field.lock {
            var params: [String: PDFValue] = ["Type": .name("TransformParams"), "Action": lock["Action"] ?? .name("All"), "V": .name("1.2")]
            params["Fields"] = lock["Fields"].map { reader.resolve($0) }
            info["Reference"] = .array([.dict([
                "Type": .name("SigRef"),
                "TransformMethod": .name("FieldMDP"),
                "TransformParams": .dict(params),
                "Data": .ref(root, 0)
            ])])
        }
        changes[sig] = .dict(info)
        edit(field.ref) { $0["V"] = .ref(sig, 0) }

        let widget = field.widgets[0]
        if let stamp = stamps.first, let look = _appearance(
            reader.dict(.ref(stamp.annot, 0)),
            widget: reader.dict(.ref(widget, 0)),
            reader: reader
        ) {
            let ap = number()
            changes[ap] = look
            edit(widget) { $0["AP"] = .dict(["N": .ref(ap, 0)]) }
        }
        if case let .ref(form, _)? = reader.dict(.ref(root, 0))["AcroForm"] {
            edit(form) { $0["SigFlags"] = .int(3) }
        } else {
            edit(root) { catalog in
                var form = reader.dict(catalog["AcroForm"])
                form["SigFlags"] = .int(3)
                catalog["AcroForm"] = .dict(form)
            }
        }

        var out = reader.appending(changes.sorted { $0.key < $1.key }, to: data)
        guard let header = out.range(of: Data("\n\(sig) 0 obj\n".utf8), in: data.count ..< out.count),
              let slot = out.range(of: Data(placeholder.utf8), in: header.upperBound ..< out.count),
              let open = out.range(of: Data("/Contents <".utf8), in: header.upperBound ..< out.count)
        else { throw Failure(errorDescription: nil) }
        let start = open.upperBound - 1, end = start + capacity * 2 + 2
        var range = "[0 \(start) \(end) \(out.count - end)"
        range += String(repeating: " ", count: placeholder.count - range.count - 1) + "]"
        out.replaceSubrange(slot, with: Data(range.utf8))
        var pos = 0
        let der = try _element([UInt8](_cms(out[..<start] + out[end...], identity: identity)), at: &pos)
        guard der.count <= capacity else { throw Failure(errorDescription: nil) }
        let hex = der.map { String(format: "%02X", $0) }.joined()
        out.replaceSubrange(start + 1 ..< start + 1 + hex.utf8.count, with: Data(hex.utf8))
        return out
    }

    static func unstamped(_ data: Data, fields: Set<String>) -> Data {
        guard !fields.isEmpty, let reader = try? PDFFileReader(data: data) else { return data }
        let stamps = reader.annotations(tagged: tag).filter { fields.contains($0.value) }
        return reader.appending(_unstamp(stamps, reader: reader).sorted { $0.key < $1.key }, to: data)
    }

    private static func _unstamp(_ stamps: [TaggedAnnotation], reader: PDFFileReader) -> [Int: PDFValue] {
        var changes: [Int: PDFValue] = [:]
        for page in Set(stamps.map(\.page)) {
            let removed = Set(stamps.filter { $0.page == page }.map(\.annot))
            let info = reader.dict(.ref(page, 0))
            let kept = (reader.resolve(info["Annots"]).array ?? []).filter { item in
                if case let .ref(num, _) = item { !removed.contains(num) } else { true }
            }
            if case let .ref(list, _)? = info["Annots"] {
                changes[list] = .array(kept)
            } else {
                changes[page] = .dict(info.merging(["Annots": .array(kept)]) { _, new in new })
            }
        }
        return changes
    }

    private static func _appearance(_ stamp: [String: PDFValue], widget: [String: PDFValue], reader: PDFFileReader) -> PDFValue? {
        guard case let .ref(form, _)? = reader.dict(stamp["AP"])["N"],
              let bbox = PageContent.rect(reader.resolve(reader.dict(.ref(form, 0))["BBox"])),
              let rect = stamp["Rect"].flatMap({ PageContent.rect(reader.resolve($0)) }),
              let target = widget["Rect"].flatMap({ PageContent.rect(reader.resolve($0)) }),
              bbox.width > 0, bbox.height > 0 else { return nil }
        let numbers = reader.resolve(reader.dict(.ref(form, 0))["Matrix"]).numbers ?? []
        let box = bbox.applying(numbers.count == 6 ? PageContent.matrix(numbers) : .identity)
        let sx = rect.width / box.width, sy = rect.height / box.height
        let place = [sx, 0, 0, sy, rect.minX - box.minX * sx - target.minX, rect.minY - box.minY * sy - target.minY]
        let content = "q " + place.map { PDFValue.format($0) }.joined(separator: " ") + " cm /S Do Q"
        return .stream([
            "Type": .name("XObject"),
            "Subtype": .name("Form"),
            "BBox": .array([.int(0), .int(0), .real(target.width), .real(target.height)]),
            "Resources": .dict(["XObject": .dict(["S": .ref(form, 0)])])
        ], Data(content.utf8))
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

    /// cms encoder writes ber indefinite lengths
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
