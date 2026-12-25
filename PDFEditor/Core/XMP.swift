import Foundation

enum XMP {
    struct Name {
        let prefix: String
        let local: String
        let uri: String

        static func rdf(_ local: String) -> Name { Name(prefix: "rdf", local: local, uri: XMP.rdf) }
        static func dc(_ local: String) -> Name { Name(prefix: "dc", local: local, uri: "http://purl.org/dc/elements/1.1/") }
        static func xmp(_ local: String) -> Name { Name(prefix: "xmp", local: local, uri: "http://ns.adobe.com/xap/1.0/") }
        static func pdf(_ local: String) -> Name { Name(prefix: "pdf", local: local, uri: "http://ns.adobe.com/pdf/1.3/") }
    }

    indirect enum Value {
        case text(String)
        case alt(String)
        case seq([Value])
        case bag([Value])
        case resource([(Name, Value)])

        fileprivate var names: [Name] {
            switch self {
            case .text, .alt: []
            case let .seq(items), let .bag(items): items.flatMap(\.names)
            case let .resource(fields): fields.flatMap { [$0.0] + $0.1.names }
            }
        }
    }

    private static let rdf = "http://www.w3.org/1999/02/22-rdf-syntax-ns#"
    private static let packet = """
    <x:xmpmeta xmlns:x="adobe:ns:meta/" x:xmptk="XMP Core 6.0.0">
       <rdf:RDF xmlns:rdf="\(rdf)">
       </rdf:RDF>
    </x:xmpmeta>
    """

    static func open(_ data: Data?) -> (XMLDocument, XMLElement)? {
        guard let data, let doc = try? XMLDocument(data: data, options: .nodePreserveAll),
              let root = find(.rdf("RDF"), in: doc).first else { return nil }
        return (doc, root)
    }

    static func find(_ name: Name, in node: XMLNode) -> [XMLElement] {
        (node.children ?? []).flatMap { child in
            let element = child as? XMLElement
            return (element.map { _is($0, name) ? [$0] : [] } ?? []) + find(name, in: child)
        }
    }

    static func write(_ changes: [(Name, Value?)], into data: Data?) -> Data? {
        guard let (doc, root) = [data, Data(packet.utf8)].lazy.compactMap(open).first else { return nil }
        for (name, value) in changes {
            _remove(name, from: root)
            if let value { _add(name, value, to: root) }
        }
        return Self.data(doc)
    }

    static func data(_ doc: XMLDocument) -> Data {
        Data(((doc.children ?? []).map { $0.xmlString(options: .nodeUseDoubleQuotes) }.joined(separator: "\n") + "\n").utf8)
    }

    private static func _is(_ node: XMLNode, _ name: Name) -> Bool {
        node.localName == name.local && node.uri == name.uri
    }

    private static func _descriptions(_ root: XMLElement) -> [XMLElement] {
        (root.children ?? []).compactMap { $0 as? XMLElement }.filter { _is($0, .rdf("Description")) }
    }

    private static func _properties(_ name: Name, of holder: XMLElement) -> [XMLNode] {
        ((holder.attributes ?? []) + (holder.children ?? [])).filter { _is($0, name) }
    }

    private static func _remove(_ name: Name, from root: XMLElement) {
        for holder in _descriptions(root) {
            let old = _properties(name, of: holder)
            guard !old.isEmpty else { continue }
            old.forEach(_detach)
            if holder.children?.contains(where: { $0.kind == .element }) != true,
               holder.attributes?.allSatisfy({ _is($0, .rdf("about")) }) != false
            {
                _detach(holder)
            }
        }
    }

    private static func _add(_ name: Name, _ value: Value, to root: XMLElement) {
        let spaces = Dictionary(([name] + value.names).map { ($0.prefix, $0.uri) }) { first, _ in first }
        let descriptions = _descriptions(root)
        if let home = descriptions.first(where: { holder in
            spaces.allSatisfy { prefix, uri in holder.namespaces?.contains { $0.name == prefix && $0.stringValue == uri } == true }
        }) {
            return _append(_node(name, value, _depth(home)), to: home)
        }
        let depth = _depth(root)
        let about = descriptions.first?.attributes?.first { _is($0, .rdf("about")) }?.stringValue ?? ""
        let description = _element(.rdf("Description"), depth, [_node(name, value, depth + 1)], ["rdf:about": about])
        for (prefix, uri) in spaces.sorted(by: { $0.key < $1.key }) {
            let space = XMLNode(kind: .namespace)
            space.name = prefix
            space.stringValue = uri
            description.addNamespace(space)
        }
        _append(description, to: root)
    }

    private static func _node(_ name: Name, _ value: Value, _ depth: Int) -> XMLElement {
        switch value {
        case let .text(text): _leaf(name, text)
        case let .alt(text): _element(name, depth, [_element(.rdf("Alt"), depth + 1, [_leaf(.rdf("li"), text, ["xml:lang": "x-default"])])])
        case let .seq(items): _list(name, "Seq", items, depth)
        case let .bag(items): _list(name, "Bag", items, depth)
        case let .resource(fields): _element(name, depth, fields.map { _node($0.0, $0.1, depth + 1) }, ["rdf:parseType": "Resource"])
        }
    }

    private static func _list(_ name: Name, _ kind: String, _ items: [Value], _ depth: Int) -> XMLElement {
        _element(name, depth, [_element(.rdf(kind), depth + 1, items.map { _node(.rdf("li"), $0, depth + 2) })])
    }

    private static func _element(_ name: Name, _ depth: Int, _ kids: [XMLNode], _ attributes: [String: String] = [:]) -> XMLElement {
        let element = _make(name, attributes)
        for kid in kids {
            element.addChild(_indent(depth + 1))
            element.addChild(kid)
        }
        element.addChild(_indent(depth))
        return element
    }

    private static func _leaf(_ name: Name, _ text: String, _ attributes: [String: String] = [:]) -> XMLElement {
        let element = _make(name, attributes)
        element.stringValue = text
        return element
    }

    private static func _make(_ name: Name, _ attributes: [String: String]) -> XMLElement {
        let element = XMLElement(name: name.prefix + ":" + name.local, uri: name.uri)
        element.setAttributesWith(attributes)
        return element
    }

    private static func _append(_ node: XMLElement, to parent: XMLElement) {
        parent.insertChildren([_indent(_depth(parent)), node], at: parent.childCount - (parent.children?.last?.kind == .text ? 1 : 0))
    }

    private static func _depth(_ node: XMLNode) -> Int {
        sequence(first: node, next: \.parent).count(where: { $0.kind == .element })
    }

    private static func _indent(_ depth: Int) -> XMLNode {
        let node = XMLNode(kind: .text)
        node.stringValue = "\n" + String(repeating: " ", count: 3 * depth)
        return node
    }

    private static func _detach(_ node: XMLNode) {
        if let prior = node.previousSibling, prior.kind == .text, prior.stringValue?.allSatisfy(\.isWhitespace) == true { prior.detach() }
        node.detach()
    }
}
