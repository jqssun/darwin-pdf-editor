import CoreGraphics
import Foundation

extension Doc {
    var version: String {
        let header = store.version ?? store.reader?.version ?? ""
        let catalog = store.resolve(store.catalog["Version"]).name ?? ""
        return catalog.compare(header, options: .numeric) == .orderedDescending ? catalog : header
    }

    func info(_ key: String) -> String? {
        store.resolve(store.dict(store.trailer["Info"])[key]).text
    }

    func setInfo(_ key: String, _ value: PDFValue?) {
        let now = Date()
        var info = store.dict(store.trailer["Info"])
        if key == "Lang", let root = store.root {
            store.update(root) { $0[key] = value }
        } else {
            info[key] = value
        }
        if key != "ModDate" { info["ModDate"] = PDFDate.value(now) }
        if let num = store.trailer["Info"]?.ref {
            store.set(num, .dict(info))
        } else {
            store.setTrailer("Info", store.add(.dict(info)))
        }
        let keys = metadata == nil ? Array(Self._xmp.keys) : key == "ModDate" ? [key] : [key, "ModDate"]
        let entries = info.merging(["Lang": store.resolve(store.catalog["Lang"])]) { $1 }
        let changes = keys.compactMap { key in Self._xmp[key].map { ($0.0, entries[key].flatMap($0.1)) } }
        if let data = XMP.write(changes + [(.xmp("MetadataDate"), Self._date(now))], into: metadata) { setMetadata(data) }
    }

    var metadata: Data? {
        try? store.decoded(store.catalog["Metadata"])
    }

    func setMetadata(_ data: Data) {
        guard let root = store.root else { return }
        if let num = store.catalog["Metadata"]?.ref, case let .stream(info, _) = store.object(num) {
            store.set(num, .stream(info.filter { !["Filter", "DecodeParms", "DL"].contains($0.key) }, data))
        } else {
            let ref = store.add(.stream(["Type": .name("Metadata"), "Subtype": .name("XML")], data))
            store.update(root) { $0["Metadata"] = ref }
        }
    }

    var isEncrypted: Bool {
        store.trailer["Encrypt"] != nil
    }

    var permissions: CGPDFAccessPermissions {
        let encrypt = store.dict(store.trailer["Encrypt"])
        guard let p = encrypt["P"]?.int else { return .all }
        return CGPDFAccessPermissions(p: p, revision: encrypt["R"]?.int ?? 2)
    }

    private static let _xmp: [String: (XMP.Name, @Sendable (PDFValue) -> XMP.Value?)] = [
        "Title": (.dc("title"), { Doc._text($0).map(XMP.Value.alt) }),
        "Author": (.dc("creator"), { Doc._text($0).map { .seq([.text($0)]) } }),
        "Subject": (.dc("description"), { Doc._text($0).map(XMP.Value.alt) }),
        "Keywords": (.pdf("Keywords"), { Doc._text($0).map(XMP.Value.text) }),
        "Creator": (.xmp("CreatorTool"), { Doc._text($0).map(XMP.Value.text) }),
        "Producer": (.pdf("Producer"), { Doc._text($0).map(XMP.Value.text) }),
        "CreationDate": (.xmp("CreateDate"), { $0.text.flatMap(PDFDate.date).map(Doc._date) }),
        "ModDate": (.xmp("ModifyDate"), { $0.text.flatMap(PDFDate.date).map(Doc._date) }),
        "Trapped": (.pdf("Trapped"), { $0.name.map(XMP.Value.text) }),
        "Lang": (.dc("language"), { Doc._text($0).map { .bag([.text($0)]) } })
    ]

    private static func _text(_ value: PDFValue) -> String? {
        value.text.flatMap { $0.isEmpty ? nil : $0 }
    }

    private static func _date(_ date: Date) -> XMP.Value {
        .text(PDFDate.iso(date))
    }
}
