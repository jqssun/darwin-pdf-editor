import CryptoKit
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

        init(errorDescription: String?) {
            self.errorDescription = errorDescription
        }

        init(status: OSStatus) {
            errorDescription = SecCopyErrorMessageString(status, nil) as String?
        }
    }

    struct Pending {
        let field: Int
        let sig: Int
        let marker: Data
        let identity: SecIdentity
    }

    private static let placeholder = "[0 9999999999 9999999999 9999999999]"

    static func dictionary(for field: Field, identity: SecIdentity, date: Date, marker: Data) -> [String: PDFValue] {
        let capacity = 8192 + 4 * (identity.certificate.map { (SecCertificateCopyData($0) as Data).count } ?? 2048)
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
        let der = try _cms(out[..<start] + out[end...], identity: pending.identity)
        guard der.count * 2 <= end - start - 2
        else { throw Failure(errorDescription: String(localized: "Signature is too large for its reserved space.")) }
        let hex = der.map { String(format: "%02X", $0) }.joined()
        out.replaceSubrange(start + 1 ..< start + 1 + hex.utf8.count, with: Data(hex.utf8))
        return out
    }

    static func checks(in doc: Doc) -> [SignatureCheck] {
        guard let data = doc.store.reader?.bytes else { return [] }
        let store = doc.store
        return doc.fields.filter { $0.type == "Sig" }.compactMap { field in
            guard let sig = field.value?.dict,
                  let range = store.resolve(sig["ByteRange"]).array?.compactMap({ store.resolve($0).int }), range.count == 4,
                  let contents = store.resolve(sig["Contents"]).data else { return nil }
            return _check(field.name, contents: contents, range: range, in: data)
        }
    }

    static func keychain<T>(_ type: CFString) -> [T] {
        var items: CFTypeRef?
        let query = [kSecClass: type, kSecMatchLimit: kSecMatchLimitAll, kSecReturnRef: true] as CFDictionary
        return SecItemCopyMatching(query, &items) == errSecSuccess ? items as? [T] ?? [] : []
    }

    private struct Verdict {
        let cert: SecCertificate?
        let date: Date?
        let intact: Bool
        let trust: SecTrust?
    }

    private static func _check(_ field: String, contents: Data, range: [Int], in data: Data) -> SignatureCheck? {
        let (a, b, c, d) = (range[0], range[1], range[2], range[3])
        guard a == 0, b > 0, c > b, d >= 0, c + d <= data.count else { return nil }
        let bytes = [UInt8](contents)
        guard let info = Node(bytes[...]),
              let verdict = _verify(info, content: data[..<b] + data[c ..< c + d], policy: SecPolicyCreateBasicX509(), depth: 0)
        else { return SignatureCheck(field: field, signer: nil, date: nil, intact: false, trusted: false, complete: false) }
        let tail = data[(c + d)...]
        return SignatureCheck(
            field: field,
            signer: verdict.cert?.summary,
            date: verdict.date,
            intact: verdict.intact,
            trusted: verdict.trust.map { SecTrustEvaluateWithError($0, nil) } ?? false,
            complete: tail.allSatisfy(PDFLexer.isWhite)
        )
    }

    private struct Node {
        let tag: UInt8
        let raw: ArraySlice<UInt8>
        let body: ArraySlice<UInt8>

        init?(_ bytes: ArraySlice<UInt8>, depth: Int = 0) {
            var pos = bytes.startIndex
            guard depth < 32, pos < bytes.endIndex, bytes[pos] != 0, bytes[pos] & 0x1F != 0x1F else { return nil }
            tag = bytes[pos]
            pos += 1
            guard pos < bytes.endIndex else { return nil }
            let first = Int(bytes[pos])
            pos += 1
            if first == 0x80 {
                guard tag & 0x20 != 0 else { return nil }
                var end = pos
                while end + 1 < bytes.endIndex, bytes[end] != 0 || bytes[end + 1] != 0 {
                    guard let child = Node(bytes[end...], depth: depth + 1) else { return nil }
                    end = child.raw.endIndex
                }
                guard end + 1 < bytes.endIndex else { return nil }
                body = bytes[pos ..< end]
                raw = bytes[bytes.startIndex ..< end + 2]
                return
            }
            var length = first
            if first & 0x80 != 0 {
                let count = first & 0x7F
                guard count <= 4, bytes.endIndex - pos >= count else { return nil }
                length = bytes[pos ..< pos + count].reduce(0) { $0 << 8 | Int($1) }
                pos += count
            }
            guard bytes.endIndex - pos >= length else { return nil }
            body = bytes[pos ..< pos + length]
            raw = bytes[bytes.startIndex ..< pos + length]
        }

        var items: [Node] {
            guard tag & 0x20 != 0 else { return [] }
            var out: [Node] = []
            var rest = body
            while !rest.isEmpty {
                guard let node = Node(rest) else { return [] }
                out.append(node)
                rest = rest[node.raw.endIndex...]
            }
            return out
        }

        var octets: [UInt8] {
            tag == 0x24 ? items.flatMap(\.body) : Array(body)
        }

        var der: [UInt8] {
            _der(tag, tag & 0x20 == 0 ? Array(body) : items.flatMap(\.der))
        }

        func item(_ index: Int) -> Node? {
            let all = items
            return all.indices.contains(index) ? all[index] : nil
        }

        func matches(_ oid: [UInt8]) -> Bool {
            item(0)?.body.elementsEqual(oid) == true
        }

        func attribute(_ type: [UInt8], single: Bool = true) -> Node? {
            let found = items.filter { $0.matches(type) }
            guard found.count == 1, let values = found[0].item(1)?.items, let first = values.first, !single || values.count == 1
            else { return nil }
            return first
        }
    }

    private struct Cert {
        let serial: Node
        let issuer: Node
        let subject: Node
        let algorithm: [UInt8]
        let validity: ClosedRange<Date>?
        let ski: [UInt8]?

        init?(_ cert: SecCertificate) {
            let der = [UInt8](SecCertificateCopyData(cert) as Data)
            guard let fields = Node(der[...])?.item(0)?.items else { return nil }
            let skip = fields.first?.tag == 0xA0 ? 1 : 0
            guard fields.count > skip + 5 else { return nil }
            (serial, issuer, subject) = (fields[skip], fields[skip + 2], fields[skip + 4])
            algorithm = Array(fields[skip + 5].item(0)?.item(0)?.body ?? [])
            let times = fields[skip + 3].items.compactMap(_date)
            validity = times.count == 2 && times[0] <= times[1] ? times[0] ... times[1] : nil
            let ext = fields.first { $0.tag == 0xA3 }?.item(0)?.items.first { $0.matches(OID.ski) }
            ski = ext?.items.last.flatMap { Node($0.octets[...]) }.map { Array($0.body) }
        }
    }

    private enum OID {
        static let signedData = oid("1.2.840.113549.1.7.2")
        static let data = oid("1.2.840.113549.1.7.1")
        static let contentType = oid("1.2.840.113549.1.9.3")
        static let messageDigest = oid("1.2.840.113549.1.9.4")
        static let signingTime = oid("1.2.840.113549.1.9.5")
        static let timeStampToken = oid("1.2.840.113549.1.9.16.2.14")
        static let tstInfo = oid("1.2.840.113549.1.9.16.1.4")
        static let ski = oid("2.5.29.14")
        static let md5 = oid("1.2.840.113549.2.5")
        static let sha1 = oid("1.3.14.3.2.26")
        static let sha256 = oid("2.16.840.1.101.3.4.2.1")
        static let sha384 = oid("2.16.840.1.101.3.4.2.2")
        static let sha512 = oid("2.16.840.1.101.3.4.2.3")
        static let rsa = oid("1.2.840.113549.1.1.1")
        static let md5RSA = oid("1.2.840.113549.1.1.4")
        static let sha1RSA = oid("1.2.840.113549.1.1.5")
        static let sha256RSA = oid("1.2.840.113549.1.1.11")
        static let sha384RSA = oid("1.2.840.113549.1.1.12")
        static let sha512RSA = oid("1.2.840.113549.1.1.13")
        static let ec = oid("1.2.840.10045.2.1")
        static let curves = [oid("1.2.840.10045.3.1.7"), oid("1.3.132.0.34"), oid("1.3.132.0.35")]
        static let sha1EC = oid("1.2.840.10045.4.1")
        static let sha256EC = oid("1.2.840.10045.4.3.2")
        static let sha384EC = oid("1.2.840.10045.4.3.3")
        static let sha512EC = oid("1.2.840.10045.4.3.4")

        static func oid(_ dotted: String) -> [UInt8] {
            let arcs = dotted.split(separator: ".").compactMap { Int($0) }
            return ([arcs[0] * 40 + arcs[1]] + arcs.dropFirst(2)).flatMap { arc -> [UInt8] in
                var out = [UInt8(arc & 0x7F)]
                var rest = arc >> 7
                while rest > 0 {
                    out.insert(UInt8(rest & 0x7F) | 0x80, at: 0)
                    rest >>= 7
                }
                return out
            }
        }
    }

    private struct Scheme {
        let hash: [UInt8]
        let rsa: [UInt8]
        let ec: [UInt8]?
        let pkcs1: SecKeyAlgorithm?
        let digest: (Data) -> [UInt8]

        static var all: [Scheme] {
            [
                Scheme(hash: OID.md5, rsa: OID.md5RSA, ec: nil, pkcs1: nil) { Array(Insecure.MD5.hash(data: $0)) },
                Scheme(hash: OID.sha1, rsa: OID.sha1RSA, ec: OID.sha1EC, pkcs1: .rsaSignatureDigestPKCS1v15SHA1) { Array(Insecure.SHA1.hash(data: $0)) },
                Scheme(hash: OID.sha256, rsa: OID.sha256RSA, ec: OID.sha256EC, pkcs1: .rsaSignatureDigestPKCS1v15SHA256) { Array(SHA256.hash(data: $0)) },
                Scheme(hash: OID.sha384, rsa: OID.sha384RSA, ec: OID.sha384EC, pkcs1: .rsaSignatureDigestPKCS1v15SHA384) { Array(SHA384.hash(data: $0)) },
                Scheme(hash: OID.sha512, rsa: OID.sha512RSA, ec: OID.sha512EC, pkcs1: .rsaSignatureDigestPKCS1v15SHA512) { Array(SHA512.hash(data: $0)) }
            ]
        }

        func verify(_ key: SecKey, scheme: [UInt8], hashed: [UInt8], signature: [UInt8]) -> Bool {
            let input: (SecKeyAlgorithm, [UInt8])
            if scheme == OID.rsa || scheme == rsa {
                input = pkcs1.map { ($0, hashed) } ?? (.rsaSignatureDigestPKCS1v15Raw, _der(0x30, _id(hash, null: true) + _der(0x04, hashed)))
            } else if let ec, scheme == ec || scheme == OID.ec || OID.curves.contains(scheme) {
                input = (.ecdsaSignatureDigestX962, hashed)
            } else {
                return false
            }
            return SecKeyVerifySignature(key, input.0, Data(input.1) as CFData, Data(signature) as CFData, nil)
        }
    }

    private static func _der(_ tag: UInt8, _ body: [UInt8]) -> [UInt8] {
        [tag] + _length(body.count) + body
    }

    private static func _length(_ count: Int) -> [UInt8] {
        guard count >= 0x80 else { return [UInt8(count)] }
        var length: [UInt8] = []
        var rest = count
        while rest > 0 {
            length.insert(UInt8(rest & 0xFF), at: 0)
            rest >>= 8
        }
        return [0x80 | UInt8(length.count)] + length
    }

    private static func _oid(_ arcs: [UInt8]) -> [UInt8] {
        _der(0x06, arcs)
    }

    private static func _id(_ oid: [UInt8], null: Bool) -> [UInt8] {
        _der(0x30, _oid(oid) + (null ? [0x05, 0x00] : []))
    }

    private static func _attribute(_ type: [UInt8], _ value: [UInt8]) -> [UInt8] {
        _der(0x30, _oid(type) + _der(0x31, value))
    }

    private static func _set(_ items: [[UInt8]]) -> [UInt8] {
        items.sorted { $0.lexicographicallyPrecedes($1) }.flatMap(\.self)
    }

    private static func _time(_ date: Date) -> [UInt8] {
        let text = PDFDate.string(from: date).dropFirst(2)
        let utc = (1950 ..< 2050).contains(Int(text.prefix(4)) ?? 2000)
        return _der(utc ? 0x17 : 0x18, Array((utc ? text.dropFirst(2) : text).utf8))
    }

    private static func _date(_ node: Node) -> Date? {
        let utc = node.tag == 0x17
        let digits = node.body.dropLast()
        guard utc || node.tag == 0x18, digits.count == (utc ? 12 : 14), node.body.last == UInt8(ascii: "Z"),
              digits.allSatisfy({ (0x30 ... 0x39).contains($0) }) else { return nil }
        let text = String(decoding: digits, as: UTF8.self)
        guard utc else { return PDFDate.formatter.date(from: text) }
        return PDFDate.formatter.date(from: ((Int(text.prefix(2)) ?? 0) >= 50 ? "19" : "20") + text)
    }

    private static func _chain(_ cert: SecCertificate) -> [SecCertificate] {
        var trust: SecTrust?
        guard SecTrustCreateWithCertificates(([cert] + keychain(kSecClassCertificate)) as CFArray, SecPolicyCreateBasicX509(), &trust) == errSecSuccess,
              let trust else { return [cert] }
        _ = SecTrustEvaluateWithError(trust, nil)
        var chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate] ?? [cert]
        if chain.count > 1, let root = chain.last.flatMap(Cert.init), root.issuer.raw == root.subject.raw { chain.removeLast() }
        return chain
    }

    private static func _cms(_ content: Data, identity: SecIdentity) throws -> [UInt8] {
        var key: SecKey?
        SecIdentityCopyPrivateKey(identity, &key)
        guard let cert = identity.certificate, let key, let parts = Cert(cert) else { throw Failure(status: errSecParam) }
        let ec = parts.algorithm == OID.ec
        let attributes = _set([
            _attribute(OID.contentType, _oid(OID.data)),
            _attribute(OID.signingTime, _time(Date())),
            _attribute(OID.messageDigest, _der(0x04, Array(SHA256.hash(data: content))))
        ])
        var error: Unmanaged<CFError>?
        let algorithm: SecKeyAlgorithm = ec ? .ecdsaSignatureMessageX962SHA256 : .rsaSignatureMessagePKCS1v15SHA256
        guard let signature = SecKeyCreateSignature(key, algorithm, Data(_der(0x31, attributes)) as CFData, &error) else {
            throw Failure(errorDescription: error?.takeRetainedValue().localizedDescription)
        }
        let digest = _id(OID.sha256, null: true)
        let signer: [[UInt8]] = [
            [0x02, 0x01, 0x01],
            _der(0x30, Array(parts.issuer.raw) + Array(parts.serial.raw)),
            digest,
            _der(0xA0, attributes),
            ec ? _id(OID.sha256EC, null: false) : _id(OID.sha256RSA, null: true),
            _der(0x04, [UInt8](signature as Data))
        ]
        let signed: [[UInt8]] = [
            [0x02, 0x01, 0x01],
            _der(0x31, digest),
            _der(0x30, _oid(OID.data)),
            _der(0xA0, _set(_chain(cert).map { [UInt8](SecCertificateCopyData($0) as Data) })),
            _der(0x31, _der(0x30, signer.flatMap(\.self)))
        ]
        return _der(0x30, _oid(OID.signedData) + _der(0xA0, _der(0x30, signed.flatMap(\.self))))
    }

    private static func _signer(_ sid: Node, in certs: [SecCertificate]) -> SecCertificate? {
        let ids = sid.items
        let matches = { (cert: SecCertificate) -> Bool in
            guard let parts = Cert(cert) else { return false }
            if sid.tag == 0x80 { return parts.ski.map { sid.body.elementsEqual($0) } ?? false }
            return ids.count == 2 && parts.issuer.raw.elementsEqual(ids[0].raw) && parts.serial.body.elementsEqual(ids[1].body)
        }
        return certs.first(where: matches) ?? keychain(kSecClassCertificate).first(where: matches)
    }

    private static func _verify(_ info: Node, content: Data, policy: SecPolicy, depth: Int) -> Verdict? {
        guard info.matches(OID.signedData),
              let signed = info.item(1)?.item(0)?.items, signed.count >= 4,
              let fields = signed.last?.item(0)?.items, fields.count >= 5 else { return nil }
        let certs = signed.first { $0.tag == 0xA0 }?.items.compactMap {
            SecCertificateCreateWithData(nil, Data($0.raw) as CFData)
        } ?? []
        let attributes = fields[3].tag == 0xA0 ? fields[3] : nil
        let shift = attributes == nil ? 0 : 1
        guard fields.count >= 5 + shift, let hash = fields[2].item(0), let scheme = fields[3 + shift].item(0) else { return nil }
        let signature = fields[4 + shift].octets
        let date = attributes?.attribute(OID.signingTime).flatMap(_date)
        guard let cert = _signer(fields[1], in: certs) else {
            return Verdict(cert: nil, date: date, intact: false, trust: nil)
        }
        let unsigned = fields.last?.tag == 0xA1 ? fields.last : nil
        let stamp = unsigned?.attribute(OID.timeStampToken, single: false).flatMap { _stamp($0, signature: signature, depth: depth + 1) }
        var trust: SecTrust?
        SecTrustCreateWithCertificates(([cert] + certs) as CFArray, policy, &trust)
        if let trust { SecTrustSetVerifyDate(trust, (stamp ?? date ?? Date()) as CFDate) }
        var intact = false
        if unsigned == nil || stamp != nil, let algorithm = Scheme.all.first(where: { hash.body.elementsEqual($0.hash) }),
           let key = SecCertificateCopyKey(cert) {
            let digest = algorithm.digest(content)
            let bound = attributes == nil || attributes?.attribute(OID.contentType)?.body.elementsEqual(signed[2].item(0)?.body ?? []) == true
                && attributes?.attribute(OID.messageDigest)?.octets == digest
            let message = attributes.map { algorithm.digest(Data([0x31] + $0.der.dropFirst())) } ?? digest
            intact = bound && algorithm.verify(key, scheme: Array(scheme.body), hashed: message, signature: signature)
        }
        return Verdict(cert: cert, date: date, intact: intact, trust: trust)
    }

    private static func _stamp(_ token: Node, signature: [UInt8], depth: Int) -> Date? {
        // fractional genTime rejected like apple tsaSupport
        guard depth <= 8, let signed = token.item(1)?.item(0)?.items, signed.count >= 4, signed.last?.items.count == 1,
              signed[2].matches(OID.tstInfo), let tst = signed[2].item(1)?.item(0)?.octets,
              let info = Node(tst[...])?.items, info.count >= 5, info[4].tag == 0x18, let time = _date(info[4]),
              let algorithm = Scheme.all.first(where: { [OID.sha1, OID.sha256].contains($0.hash) && info[2].item(0)?.matches($0.hash) == true }),
              info[2].item(1)?.octets == algorithm.digest(Data(signature)),
              let policy = SecPolicyCreateWithProperties(kSecPolicyAppleTimeStamping, nil),
              let verdict = _verify(token, content: Data(tst), policy: policy, depth: depth), verdict.intact,
              let trust = verdict.trust, verdict.cert.flatMap(Cert.init)?.validity?.contains(time) == true
        else { return nil }
        var error: CFError?
        return SecTrustEvaluateWithError(trust, &error) || error.map(CFErrorGetCode) == Int(errSecCertificateExpired) ? time : nil
    }
}

extension SecIdentity {
    var certificate: SecCertificate? {
        var cert: SecCertificate?
        SecIdentityCopyCertificate(self, &cert)
        return cert
    }
}

extension SecCertificate {
    var summary: String? {
        SecCertificateCopySubjectSummary(self) as String?
    }
}
