import UniformTypeIdentifiers

extension Clipboard {
    static let general = Clipboard()

    func write(_ string: String) {
        write([[(UTType.utf8PlainText.identifier, string)]])
    }
}
