#if os(iOS)
import Foundation

class XMLNode {
    enum Kind {
        case document
        case element
        case attribute
        case namespace
        case processingInstruction
        case comment
        case text
    }

    struct Options: OptionSet {
        let rawValue: Int

        static let nodeUseDoubleQuotes = Options(rawValue: 1 << 0)
        static let nodePreserveAll = Options(rawValue: 1 << 1)
    }

    let kind: Kind
    var name: String?
    var uri: String?
    fileprivate(set) weak var parent: XMLNode?
    fileprivate var nodes: [XMLNode] = []
    private var value = ""

    init(kind: Kind) {
        self.kind = kind
    }

    var children: [XMLNode]? {
        kind == .element || kind == .document ? nodes : nil
    }

    var childCount: Int {
        nodes.count
    }

    var localName: String? {
        name.map { $0.split(separator: ":").last.map(String.init) ?? $0 }
    }

    var stringValue: String? {
        get {
            guard kind == .element || kind == .document else { return value }
            return nodes.filter { $0.kind == .text || $0.kind == .element }.compactMap(\.stringValue).joined()
        }
        set {
            guard kind == .element else {
                value = newValue ?? ""
                return
            }
            let text = XMLNode(kind: .text)
            text.value = newValue ?? ""
            nodes.forEach { $0.parent = nil }
            nodes = [text]
            text.parent = self
        }
    }

    var previousSibling: XMLNode? {
        guard let siblings = parent?.nodes, let index = siblings.firstIndex(where: { $0 === self }), index > 0 else { return nil }
        return siblings[index - 1]
    }

    func detach() {
        guard let parent else { return }
        parent.nodes.removeAll { $0 === self }
        (parent as? XMLElement)?._unlink(self)
        self.parent = nil
    }

    var xmlString: String {
        xmlString(options: [])
    }

    func xmlString(options: Options) -> String {
        switch kind {
        case .document: nodes.map { $0.xmlString(options: options) }.joined()
        case .element: (self as? XMLElement)?._markup(options) ?? ""
        case .attribute: "\(name ?? "")=\"\(Self._escape(value, attribute: true))\""
        case .namespace: (name.map { $0.isEmpty ? "xmlns" : "xmlns:\($0)" } ?? "xmlns") + "=\"\(Self._escape(value, attribute: true))\""
        case .processingInstruction: "<?\(name ?? "")\(value.isEmpty ? "" : " " + value)?>"
        case .comment: "<!--\(value)-->"
        case .text: Self._escape(value, attribute: false)
        }
    }

    fileprivate func _append(_ child: XMLNode) {
        child.detach()
        nodes.append(child)
        child.parent = self
    }

    // char refs from canonical xml
    private static func _escape(_ text: String, attribute: Bool) -> String {
        var out = ""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\r": out += "&#xD;"
            case "\"" where attribute: out += "&quot;"
            case "\t" where attribute: out += "&#x9;"
            case "\n" where attribute: out += "&#xA;"
            default: out.unicodeScalars.append(scalar)
            }
        }
        return out
    }
}

final class XMLElement: XMLNode {
    private var attributeNodes: [XMLNode] = []
    private var namespaceNodes: [XMLNode] = []

    init(name: String, uri: String? = nil) {
        super.init(kind: .element)
        self.name = name
        self.uri = uri
    }

    convenience init(name: String, stringValue: String?) {
        self.init(name: name)
        if let stringValue { self.stringValue = stringValue }
    }

    var attributes: [XMLNode]? {
        attributeNodes.isEmpty ? nil : attributeNodes
    }

    var namespaces: [XMLNode]? {
        get { namespaceNodes.isEmpty ? nil : namespaceNodes }
        set {
            namespaceNodes.forEach { $0.parent = nil }
            namespaceNodes = []
            newValue?.forEach(addNamespace)
        }
    }

    func attribute(forName name: String) -> XMLNode? {
        attributeNodes.first { $0.name == name }
    }

    func elements(forLocalName name: String, uri: String?) -> [XMLElement] {
        nodes.compactMap { $0 as? XMLElement }.filter { $0.localName == name && $0.uri == uri }
    }

    func setAttributesWith(_ attributes: [String: String]) {
        attributeNodes.forEach { $0.parent = nil }
        attributeNodes = attributes.sorted { $0.key < $1.key }.map { key, value in
            let node = XMLNode(kind: .attribute)
            node.name = key
            node.stringValue = value
            node.parent = self
            return node
        }
    }

    func addAttribute(_ attribute: XMLNode) {
        attributeNodes.append(attribute)
        attribute.parent = self
    }

    func addNamespace(_ space: XMLNode) {
        namespaceNodes.append(space)
        space.parent = self
    }

    func addChild(_ child: XMLNode) {
        _append(child)
    }

    func setChildren(_ children: [XMLNode]?) {
        nodes.forEach { $0.parent = nil }
        nodes = []
        children?.forEach(_append)
    }

    func insertChildren(_ children: [XMLNode], at index: Int) {
        for (offset, child) in children.enumerated() {
            child.detach()
            nodes.insert(child, at: index + offset)
            child.parent = self
        }
    }

    fileprivate func _unlink(_ node: XMLNode) {
        attributeNodes.removeAll { $0 === node }
        namespaceNodes.removeAll { $0 === node }
    }

    fileprivate func _markup(_ options: Options) -> String {
        let head = ([name ?? ""] + (namespaceNodes + attributeNodes).map { $0.xmlString(options: options) }).joined(separator: " ")
        return "<\(head)>" + nodes.map { $0.xmlString(options: options) }.joined() + "</\(name ?? "")>"
    }
}

final class XMLDocument: XMLNode {
    convenience init(data: Data, options: Options = []) throws {
        self.init(kind: .document)
        let parser = XMLParser(data: data)
        let builder = _Builder(self)
        parser.delegate = builder
        guard parser.parse() else { throw parser.parserError ?? CocoaError(.coderReadCorrupt) }
    }

    func rootElement() -> XMLElement? {
        nodes.lazy.compactMap { $0 as? XMLElement }.first
    }
}

private final class _Builder: NSObject, XMLParserDelegate {
    private var stack: [XMLNode]
    private var scopes: [[String: String]] = [["xml": "http://www.w3.org/XML/1998/namespace"]]

    init(_ doc: XMLDocument) {
        stack = [doc]
    }

    func parser(
        _ parser: XMLParser,
        didStartElement name: String,
        namespaceURI: String?,
        qualifiedName: String?,
        attributes: [String: String] = [:]
    ) {
        var scope = scopes.last ?? [:]
        var spaces: [XMLNode] = []
        for (key, value) in attributes where key == "xmlns" || key.hasPrefix("xmlns:") {
            let prefix = key == "xmlns" ? "" : String(key.dropFirst(6))
            scope[prefix] = value
            let space = XMLNode(kind: .namespace)
            space.name = prefix
            space.stringValue = value
            spaces.append(space)
        }
        scopes.append(scope)
        let element = XMLElement(name: name, uri: scope[_prefix(name) ?? ""])
        spaces.sorted { ($0.name ?? "") < ($1.name ?? "") }.forEach(element.addNamespace)
        for (key, value) in attributes.sorted(by: { $0.key < $1.key }) where key != "xmlns" && !key.hasPrefix("xmlns:") {
            let attribute = XMLNode(kind: .attribute)
            attribute.name = key
            attribute.uri = _prefix(key).flatMap { scope[$0] }
            attribute.stringValue = value
            element.addAttribute(attribute)
        }
        stack.last?._append(element)
        stack.append(element)
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        stack.removeLast()
        scopes.removeLast()
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        _text(string)
    }

    func parser(_ parser: XMLParser, foundIgnorableWhitespace whitespace: String) {
        _text(whitespace)
    }

    func parser(_ parser: XMLParser, foundCDATA block: Data) {
        _text(String(decoding: block, as: UTF8.self))
    }

    func parser(_ parser: XMLParser, foundComment comment: String) {
        let node = XMLNode(kind: .comment)
        node.stringValue = comment
        stack.last?._append(node)
    }

    func parser(_ parser: XMLParser, foundProcessingInstructionWithTarget target: String, data: String?) {
        let node = XMLNode(kind: .processingInstruction)
        node.name = target
        node.stringValue = data
        stack.last?._append(node)
    }

    private func _text(_ string: String) {
        guard let holder = stack.last, holder.kind == .element else { return }
        if let last = holder.nodes.last, last.kind == .text {
            last.stringValue = (last.stringValue ?? "") + string
        } else {
            let node = XMLNode(kind: .text)
            node.stringValue = string
            holder._append(node)
        }
    }

    private func _prefix(_ name: String) -> String? {
        name.contains(":") ? name.split(separator: ":").first.map(String.init) : nil
    }
}
#endif
