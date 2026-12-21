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
        var info = store.dict(store.trailer["Info"])
        info[key] = value
        if key != "ModDate" { info["ModDate"] = PDFDate.value(Date()) }
        if let num = store.trailer["Info"]?.ref {
            store.set(num, .dict(info))
        } else {
            store.setTrailer("Info", store.add(.dict(info)))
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
}
