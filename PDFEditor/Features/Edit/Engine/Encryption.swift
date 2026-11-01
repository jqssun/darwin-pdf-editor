import Foundation

/// pdfkit drops aes-256 and garbles rc4-40 when saving
enum Encryption {
    static func restored(_ data: Data, source: Data, password: String) -> Data {
        guard let original = try? PDFFileReader(data: source, password: password), let security = original.security,
              let encrypt = original.trailer["Encrypt"], let saved = try? PDFFileReader(data: data) else { return data }
        let reused = if case let .ref(num, _) = saved.trailer["Encrypt"] { num } else { saved.nextNumber }
        var writer = PDFFileWriter()
        for num in 1 ... max(reused, saved.nextNumber - 1) {
            var value = saved.objects[num] ?? .null
            if case let .stream(dict, _) = value, ["XRef", "ObjStm"].contains(dict["Type"]?.name) { value = .null }
            _ = writer.add(num == reused ? original.resolve(encrypt) : security.encrypted(value, num: num, gen: 0))
        }
        var trailer: [String: PDFValue] = ["ID": original.resolve(original.trailer["ID"]), "Encrypt": .ref(reused, 0)]
        trailer["Info"] = saved.trailer["Info"]
        return writer.data(root: saved.trailer["Root"] ?? .null, trailer: trailer)
    }
}
