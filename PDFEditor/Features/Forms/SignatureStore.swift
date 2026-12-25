import Combine
import Foundation

@MainActor
final class SignatureStore: ObservableObject {
    static let key = "PDFEditor.signatures"
    static let shared = SignatureStore(defaults: .standard)

    @Published private(set) var mine: [any Signature]
    private let defaults: UserDefaults
    private let readable: Bool

    init(defaults: UserDefaults) {
        self.defaults = defaults
        let decoded = Self.decode(defaults.data(forKey: Self.key))
        mine = decoded ?? []
        readable = decoded != nil
    }

    func add(_ signature: any Signature) {
        mine.append(signature)
        _save()
    }

    func replace(_ old: any Signature, with new: any Signature) {
        guard let index = mine.firstIndex(where: { $0.uid == old.uid }) else { return add(new) }
        mine[index] = new
        _save()
    }

    func remove(_ signature: any Signature) {
        mine.removeAll { $0.uid == signature.uid }
        _save()
    }

    static func encode(_ signatures: [any Signature]) -> Data? {
        try? NSKeyedArchiver.archivedData(withRootObject: signatures as NSArray, requiringSecureCoding: true)
    }

    static func decode(_ data: Data?) -> [any Signature]? {
        guard let data else { return [] }
        let classes: [AnyClass] = [NSArray.self, InkSignature.self, TextSignature.self, ImageSignature.self]
        let list = try? NSKeyedUnarchiver.unarchivedObject(ofClasses: classes, from: data) as? [Any]
        return list?.compactMap { $0 as? any Signature }
    }

    private func _save() {
        guard readable, let data = Self.encode(mine) else { return }
        defaults.set(data, forKey: Self.key)
    }
}
