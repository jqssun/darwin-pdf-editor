import Foundation

enum AKBookmarks {
    private static let preview = "http://ns.apple.com/Preview/1.0/"
    private static let rdf = "http://www.w3.org/1999/02/22-rdf-syntax-ns#"
    private static let packet = """
    <x:xmpmeta xmlns:x="adobe:ns:meta/" x:xmptk="XMP Core 6.0.0">
       <rdf:RDF xmlns:rdf="\(rdf)">
       </rdf:RDF>
    </x:xmpmeta>
    """

    static func read(_ xmp: Data?) -> [Int] {
        guard let xmp, let doc = try? XMLDocument(data: xmp) else { return [] }
        return _find("Bookmarks", preview, in: doc).flatMap { _find("PageIndex", preview, in: $0) }.compactMap { node in
            node.stringValue.flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        }
    }

    static func write(_ pages: IndexSet, into xmp: Data?) -> Data? {
        guard let (doc, root) = [xmp, Data(packet.utf8)].lazy.compactMap(_open).first else { return nil }
        for old in _find("Bookmarks", preview, in: root) {
            let holder = old.parent as? XMLElement
            _detach(old)
            if let holder, holder !== root, holder.children?.contains(where: { $0.kind == .element }) != true,
               holder.attributes?.allSatisfy({ $0.localName == "about" && $0.uri == rdf }) != false
            {
                _detach(holder)
            }
        }
        if !pages.isEmpty {
            let depth = sequence(first: root as XMLNode, next: \.parent).count(where: { $0.kind == .element })
            let items = pages.map { page in
                _element(
                    "rdf:li",
                    rdf,
                    depth + 3,
                    [_leaf("PageIndex", String(page)), _leaf("UUID", UUID().uuidString)],
                    ["rdf:parseType": "Resource"]
                )
            }
            let marks = _element("apple-preview:Bookmarks", preview, depth + 1, [_element("rdf:Seq", rdf, depth + 2, items)])
            let description = _element("rdf:Description", rdf, depth, [marks], ["rdf:about": ""])
            let space = XMLNode(kind: .namespace)
            space.name = "apple-preview"
            space.stringValue = preview
            description.addNamespace(space)
            root.insertChildren([_indent(depth), description], at: root.childCount - (root.children?.last?.kind == .text ? 1 : 0))
        }
        return Data(((doc.children ?? []).map { $0.xmlString(options: .nodeUseDoubleQuotes) }.joined(separator: "\n") + "\n").utf8)
    }

    private static func _open(_ data: Data?) -> (XMLDocument, XMLElement)? {
        guard let data, let doc = try? XMLDocument(data: data, options: .nodePreserveAll),
              let root = _find("RDF", rdf, in: doc).first else { return nil }
        return (doc, root)
    }

    private static func _find(_ name: String, _ uri: String, in node: XMLNode) -> [XMLElement] {
        (node.children ?? []).flatMap { child in
            let element = child as? XMLElement
            return (element.map { $0.localName == name && $0.uri == uri ? [$0] : [] } ?? []) + _find(name, uri, in: child)
        }
    }

    private static func _element(
        _ name: String,
        _ uri: String,
        _ depth: Int,
        _ kids: [XMLNode],
        _ attributes: [String: String] = [:]
    ) -> XMLElement {
        let element = XMLElement(name: name, uri: uri)
        element.setAttributesWith(attributes)
        for kid in kids {
            element.addChild(_indent(depth + 1))
            element.addChild(kid)
        }
        element.addChild(_indent(depth))
        return element
    }

    private static func _leaf(_ name: String, _ value: String) -> XMLElement {
        let element = XMLElement(name: "apple-preview:" + name, uri: preview)
        element.stringValue = value
        return element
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
