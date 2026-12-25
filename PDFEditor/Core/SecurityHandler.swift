import CommonCrypto
import CoreGraphics
import CryptoKit
import Foundation

extension CGPDFAccessPermissions {
    static let all: Self = [
        .allowsLowQualityPrinting, .allowsHighQualityPrinting, .allowsDocumentChanges, .allowsDocumentAssembly,
        .allowsContentCopying, .allowsContentAccessibility, .allowsCommenting, .allowsFormFieldEntry
    ]

    private static let bits: [(flag: Self, bit: Int)] = [
        (.allowsLowQualityPrinting, 3), (.allowsDocumentChanges, 4), (.allowsContentCopying, 5), (.allowsCommenting, 6),
        (.allowsFormFieldEntry, 9), (.allowsContentAccessibility, 10), (.allowsDocumentAssembly, 11), (.allowsHighQualityPrinting, 12)
    ]

    private static let legacy: [(flag: Self, bit: Int)] = [
        (.allowsLowQualityPrinting, 3), (.allowsHighQualityPrinting, 3), (.allowsDocumentChanges, 4), (.allowsDocumentAssembly, 4),
        (.allowsContentCopying, 5), (.allowsContentAccessibility, 5), (.allowsCommenting, 6)
    ]

    init(p: Int, revision: Int) {
        let on = { (bit: Int) in p >> (bit - 1) & 1 == 1 }
        self = (revision >= 3 ? Self.bits : Self.legacy).reduce(into: []) { if on($1.bit) { $0.insert($1.flag) } }
        if on(6) { insert(.allowsFormFieldEntry) }
        if !on(3) { remove(.allowsHighQualityPrinting) }
    }

    var p: Int {
        Self.bits.reduce(-4) { contains($1.flag) ? $0 : $0 & ~(1 << ($1.bit - 1)) }
    }
}

struct SecurityHandler {
    enum Cipher { case none, rc4, aes }

    struct Unsupported: Error {
        let certificate: Bool
    }

    let key: Data
    let revision: Int
    let strings: Cipher
    let streams: Cipher
    let metadata: Bool
    var document: Int?

    private static let publicKey: Set = ["adbe.pkcs7.s3", "adbe.pkcs7.s4", "adbe.pkcs7.s5"]

    private static let padding = Data([
        0x28, 0xBF, 0x4E, 0x5E, 0x4E, 0x75, 0x8A, 0x41, 0x64, 0x00, 0x4E, 0x56, 0xFF, 0xFA, 0x01, 0x08,
        0x2E, 0x2E, 0x00, 0xB6, 0xD0, 0x68, 0x3E, 0x80, 0x2F, 0x0C, 0xA9, 0xFE, 0x64, 0x53, 0x69, 0x7A
    ])

    init(_ dict: [String: PDFValue], id: Data, password: String) throws {
        guard dict["Filter"]?.name == "Standard", let revision = dict["R"]?.int, (2 ... 6).contains(revision),
              let owner = dict["O"]?.data, let user = dict["U"]?.data
        else { throw Unsupported(certificate: Self.publicKey.contains(dict["SubFilter"]?.name ?? "")) }
        let version = dict["V"]?.int ?? 0
        let metadata = dict["EncryptMetadata"] != .bool(false)
        self.revision = revision
        self.metadata = metadata
        let filters = dict["CF"]?.dict ?? [:]
        func cipher(_ name: String?) -> Cipher {
            switch version {
            case 1, 2, 3: .rc4
            case 4, 5:
                switch filters[name ?? "Identity"]?["CFM"]?.name {
                case "V2": .rc4
                case "AESV2", "AESV3": .aes
                default: .none
                }
            default: .none
            }
        }
        strings = cipher(dict["StrF"]?.name)
        streams = cipher(dict["StmF"]?.name)
        if revision >= 5 {
            let secret = Self._secret(password)
            // permissions unenforced
            guard let key = Self._modern(secret, owner: owner, user: user, dict: dict) else { throw PDFFileReader.Locked() }
            self.key = key
        } else {
            let length = version == 1 ? 5 : min(16, max(5, (dict["Length"]?.int ?? (version >= 4 ? 128 : 40)) / 8))
            let permissions = UInt32(bitPattern: Int32(truncatingIfNeeded: dict["P"]?.int ?? 0))
            var salt = owner.prefix(32)
            salt.append(contentsOf: [0, 8, 16, 24].map { UInt8(permissions >> $0 & 0xFF) })
            salt.append(id)
            if revision >= 4, !metadata { salt.append(contentsOf: [0xFF, 0xFF, 0xFF, 0xFF]) }
            let secret = PDFDocEncoding.encode(password) ?? password.data(using: .isoLatin1, allowLossyConversion: true) ?? Data()
            let candidates = [Self._pad(secret), Self._owner(secret, owner: owner, length: length, revision: revision)].map {
                Self._legacy($0 + salt, length: length, revision: revision)
            }
            guard let key = candidates.first(where: { Self._matches($0, user: user, id: id, revision: revision) }) else {
                throw PDFFileReader.Locked()
            }
            self.key = key
        }
    }

    private init(key: Data) {
        self.key = key
        revision = 6
        strings = .aes
        streams = .aes
        metadata = true
    }

    static func make(user: String, owner: String, permissions: CGPDFAccessPermissions) -> (SecurityHandler, [String: PDFValue]) {
        let key = _random(32)
        let ownerSecret = _secret(owner.isEmpty ? user : owner)
        let userSecret = _secret(user)
        let userSalts = _random(16)
        let u = _hash(userSecret, salt: userSalts.prefix(8), extra: Data(), revision: 6) + userSalts
        let ue = _cipher(
            CCAlgorithm(kCCAlgorithmAES),
            key: _hash(userSecret, salt: userSalts.suffix(8), extra: Data(), revision: 6),
            iv: Data(count: 16),
            data: key,
            encrypt: true,
            padded: false
        ) ?? Data()
        let ownerSalts = _random(16)
        let o = _hash(ownerSecret, salt: ownerSalts.prefix(8), extra: u, revision: 6) + ownerSalts
        let oe = _cipher(
            CCAlgorithm(kCCAlgorithmAES),
            key: _hash(ownerSecret, salt: ownerSalts.suffix(8), extra: u, revision: 6),
            iv: Data(count: 16),
            data: key,
            encrypt: true,
            padded: false
        ) ?? Data()
        let permissions = Int32(truncatingIfNeeded: permissions.p)
        var block = Data((0 ..< 4).map { UInt8(truncatingIfNeeded: permissions >> ($0 * 8)) })
        block.append(contentsOf: [0xFF, 0xFF, 0xFF, 0xFF, UInt8(ascii: "T"), UInt8(ascii: "a"), UInt8(ascii: "d"), UInt8(ascii: "b")])
        block.append(_random(4))
        let perms = _cipher(CCAlgorithm(kCCAlgorithmAES), key: key, data: block, encrypt: true, padded: false, ecb: true) ?? Data()
        // length in bytes
        let filter: [String: PDFValue] = ["CFM": .name("AESV3"), "AuthEvent": .name("DocOpen"), "Length": .int(32)]
        return (SecurityHandler(key: key), [
            "Filter": .name("Standard"), "V": .int(5), "R": .int(6),
            "CF": .dict(["StdCF": .dict(filter)]), "StmF": .name("StdCF"), "StrF": .name("StdCF"),
            "O": .string(o), "U": .string(u), "OE": .string(oe), "UE": .string(ue), "Perms": .string(perms),
            "P": .int(Int(permissions)), "EncryptMetadata": .bool(true)
        ])
    }

    func decrypted(_ value: PDFValue, num: Int, gen: Int) -> PDFValue {
        _transform(value, num: num, gen: gen, encrypt: false)
    }

    func encrypted(_ value: PDFValue, num: Int, gen: Int) -> PDFValue {
        _transform(value, num: num, gen: gen, encrypt: true)
    }

    private func _transform(_ value: PDFValue, num: Int, gen: Int, encrypt: Bool) -> PDFValue {
        switch value {
        case let .string(data):
            return .string(_crypt(data, cipher: strings, num: num, gen: gen, encrypt: encrypt))
        case let .array(items):
            return .array(items.map { _transform($0, num: num, gen: gen, encrypt: encrypt) })
        case let .dict(entries):
            let signature = entries["ByteRange"] != nil || ["Sig", "DocTimeStamp"].contains(entries["Type"]?.name)
            var out = entries.mapValues { _transform($0, num: num, gen: gen, encrypt: encrypt) }
            if signature { out["Contents"] = entries["Contents"] }
            return .dict(out)
        case let .stream(entries, data):
            guard entries["Type"]?.name != "XRef" else { return value }
            let filters = entries["Filter"]?.array ?? [entries["Filter"] ?? .null]
            let plain = num == document && !metadata || filters.contains(.name("Crypt")) || entries["F"] != nil
            let dict = entries.mapValues { _transform($0, num: num, gen: gen, encrypt: encrypt) }
            return .stream(dict, plain ? data : _crypt(data, cipher: streams, num: num, gen: gen, encrypt: encrypt))
        default:
            return value
        }
    }

    private func _crypt(_ data: Data, cipher: Cipher, num: Int, gen: Int, encrypt: Bool) -> Data {
        switch cipher {
        case .none:
            return data
        case .rc4:
            return Self._cipher(CCAlgorithm(kCCAlgorithmRC4), key: _objectKey(num, gen, aes: false), data: data, encrypt: true) ?? data
        case .aes:
            let key = _objectKey(num, gen, aes: true)
            if encrypt {
                let iv = Self._random(16)
                return iv + (Self._cipher(CCAlgorithm(kCCAlgorithmAES), key: key, iv: iv, data: data, encrypt: true) ?? Data())
            }
            guard data.count > 16 else { return Data() }
            let iv = data.prefix(16)
            let body = data.dropFirst(16)
            return Self._cipher(CCAlgorithm(kCCAlgorithmAES), key: key, iv: iv, data: body, encrypt: false)
                ?? Self._cipher(CCAlgorithm(kCCAlgorithmAES), key: key, iv: iv, data: body, encrypt: false, padded: false) ?? Data()
        }
    }

    private func _objectKey(_ num: Int, _ gen: Int, aes: Bool) -> Data {
        guard revision < 5 else { return key }
        var input = key
        input.append(contentsOf: [
            UInt8(num & 0xFF),
            UInt8(num >> 8 & 0xFF),
            UInt8(num >> 16 & 0xFF),
            UInt8(gen & 0xFF),
            UInt8(gen >> 8 & 0xFF)
        ])
        if aes { input.append(contentsOf: Array("sAlT".utf8)) }
        return Data(Insecure.MD5.hash(data: input)).prefix(min(key.count + 5, 16))
    }

    private static func _secret(_ password: String) -> Data {
        Data(password.precomposedStringWithCompatibilityMapping.utf8.prefix(127))
    }

    private static func _random(_ count: Int) -> Data {
        Data((0 ..< count).map { _ in UInt8.random(in: 0 ... 255) })
    }

    private static func _pad(_ password: Data) -> Data {
        Data((password.prefix(32) + padding).prefix(32))
    }

    private static func _legacy(_ input: Data, length: Int, revision: Int) -> Data {
        var hash = Data(Insecure.MD5.hash(data: input))
        if revision >= 3 {
            for _ in 0 ..< 50 {
                hash = Data(Insecure.MD5.hash(data: hash.prefix(length)))
            }
        }
        return hash.prefix(revision == 2 ? 5 : length)
    }

    private static func _matches(_ key: Data, user: Data, id: Data, revision: Int) -> Bool {
        if revision == 2 { return _rc4(key, padding) == user.prefix(32) }
        var check = _rc4(key, Data(Insecure.MD5.hash(data: padding + id)))
        for round in 1 ... 19 {
            check = _rc4(Data(key.map { $0 ^ UInt8(round) }), check)
        }
        return check == user.prefix(16)
    }

    /// truncated md5
    private static func _owner(_ password: Data, owner: Data, length: Int, revision: Int) -> Data {
        let key = _legacy(_pad(password), length: length, revision: revision)
        if revision == 2 { return _rc4(key, owner.prefix(32)) }
        var out = owner.prefix(32)
        for round in (0 ... 19).reversed() {
            out = _rc4(Data(key.map { $0 ^ UInt8(round) }), out)
        }
        return Data(out)
    }

    private static func _modern(_ password: Data, owner: Data, user: Data, dict: [String: PDFValue]) -> Data? {
        guard owner.count >= 48, user.count >= 48 else { return nil }
        let revision = dict["R"]?.int ?? 6
        let owned = user.prefix(48)
        if _hash(password, salt: owner.subdata(in: 32 ..< 40), extra: owned, revision: revision) == owner.prefix(32),
           let wrapped = dict["OE"]?.data
        {
            let middle = _hash(password, salt: owner.subdata(in: 40 ..< 48), extra: owned, revision: revision)
            return _cipher(CCAlgorithm(kCCAlgorithmAES), key: middle, iv: Data(count: 16), data: wrapped, encrypt: false, padded: false)
        }
        if _hash(password, salt: user.subdata(in: 32 ..< 40), extra: Data(), revision: revision) == user.prefix(32),
           let wrapped = dict["UE"]?.data
        {
            let middle = _hash(password, salt: user.subdata(in: 40 ..< 48), extra: Data(), revision: revision)
            return _cipher(CCAlgorithm(kCCAlgorithmAES), key: middle, iv: Data(count: 16), data: wrapped, encrypt: false, padded: false)
        }
        return nil
    }

    private static func _hash(_ password: Data, salt: Data, extra: Data, revision: Int) -> Data {
        var hash = Data(SHA256.hash(data: password + salt + extra))
        guard revision >= 6 else { return hash }
        var round = 0
        while true {
            let block = Data([Data](repeating: password + hash + extra, count: 64).joined())
            let mixed = _cipher(
                CCAlgorithm(kCCAlgorithmAES),
                key: hash.prefix(16),
                iv: hash.subdata(in: 16 ..< 32),
                data: block,
                encrypt: true,
                padded: false
            ) ?? Data()
            hash = switch mixed.prefix(16).reduce(0, { $0 + Int($1) }) % 3 {
            case 0: Data(SHA256.hash(data: mixed))
            case 1: Data(SHA384.hash(data: mixed))
            default: Data(SHA512.hash(data: mixed))
            }
            round += 1
            if round >= 64, Int(mixed.last ?? 0) <= round - 32 { break }
        }
        return hash.prefix(32)
    }

    private static func _rc4(_ key: Data, _ data: Data) -> Data {
        _cipher(CCAlgorithm(kCCAlgorithmRC4), key: key, data: data, encrypt: true) ?? Data()
    }

    private static func _cipher(
        _ algorithm: CCAlgorithm,
        key: Data,
        iv: Data? = nil,
        data: Data,
        encrypt: Bool,
        padded: Bool = true,
        ecb: Bool = false
    ) -> Data? {
        var out = Data(count: data.count + kCCBlockSizeAES128)
        var moved = 0
        var options = algorithm == CCAlgorithm(kCCAlgorithmAES) && padded ? CCOptions(kCCOptionPKCS7Padding) : 0
        if ecb { options |= CCOptions(kCCOptionECBMode) }
        let status = out.withUnsafeMutableBytes { target in
            data.withUnsafeBytes { source in
                key.withUnsafeBytes { secret in
                    (iv ?? Data()).withUnsafeBytes { vector in
                        CCCrypt(
                            CCOperation(encrypt ? kCCEncrypt : kCCDecrypt),
                            algorithm,
                            options,
                            secret.baseAddress,
                            key.count,
                            iv == nil ? nil : vector.baseAddress,
                            source.baseAddress,
                            data.count,
                            target.baseAddress,
                            target.count,
                            &moved
                        )
                    }
                }
            }
        }
        return status == kCCSuccess ? out.prefix(moved) : nil
    }
}
