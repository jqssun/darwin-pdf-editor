#if os(macOS)
import AppKit
#else
import UIKit
#endif

extension MCPTool {
    static let contents = MCPTool(
        name: "Contents",
        description: """
        Text and images of a page. With only page you get its blocks (paragraphs of text) and images. Their ids change with every \
        edit, so use the ones from the last result.

        To add text, pass text and point. It looks like what is set in the app unless you additionally pass font, size, color or Q. \ 
        To add an image, pass path and Rect.

        To change a block, pass its id and the new text. Add find to replace only that phrase, everywhere in the block or, without \
        an id, on the page. point moves a block and width wraps it differently. Its font, size, color and alignment cannot be \
        changed.

        To change an image, pass its id and one of path (another image), Rect (new position and size) or Alt (alternate text, tags \
        it as a Figure).

        op delete removes a block or image. substituted lists fonts that were missing and what was used instead.
        """,
        input: MCPSchema.object([
            "page": MCPSchema.page,
            "pages": MCPSchema.array(["type": "integer"], "add the same text or image to each"),
            "id": MCPSchema.string("e.g. t0@0 (block) or i0@0 (image)"),
            "text": MCPSchema.string(),
            "find": MCPSchema.string("case-sensitive"),
            "point": MCPSchema.array(["type": "number"], "top left [x y], new text starts a bit lower", count: 2),
            "width": MCPSchema.number("wrap width, none by default"),
            "font": MCPSchema.string("PostScript name, e.g. Helvetica-Bold, or the font of a block on the page"),
            "size": MCPSchema.number(),
            "Q": MCPSchema.integer("0 left, 1 center, 2 right (needs width)"),
            "color": MCPSchema.color(),
            "path": MCPSchema.string("PNG, JPEG, HEIC or TIFF"),
            "Rect": MCPSchema.array(["type": "number"], "new images keep their proportions, existing ones are stretched to fit", count: 4),
            "Alt": MCPSchema.string(),
            "op": MCPSchema.string(oneOf: ["delete"])
        ])
    ) { document, input in
        let editor = try document.editor()
        let session = editor.session(ContentsSession.self)
        if input.has("pages") {
            guard !input.has("id"), !input.has("find"), !input.has("op"), input.has("text") || input.has("path") else {
                throw MCPError("pages is only for adding text or images")
            }
            let indices = try document.pages(input)
            let additions = try indices.compactMap { index in try editor.doc.page(at: index).map { page in (index: index, page: page, edit: try _addition(input, on: page, among: session.blocks(of: page))) } }
            let name = additions[0].edit.name
            try document.perform(name) { _ in
                for addition in additions { try session.edit(on: addition.page, name: name, addition.edit.change) }
            }
            let results = additions.compactMap { addition in session.content(of: addition.page).map { _listing(session, $0, page: addition.page, index: addition.index, document: document) } }
            let substituted = Set(additions.flatMap(\.edit.substituted)).sorted().map(JSON.string)
            var out: [String: JSON] = ["document": .string(document.name), "results": .array(results)]
            if !substituted.isEmpty { out["substituted"] = .array(substituted) }
            return .json(.object(out))
        }
        let (index, page) = try document.page(input)
        guard session.content(of: page) != nil else { throw MCPError("cannot read the content of page \(index)") }
        let edit = { (name: String, change: (PageContent) throws -> Void) in try _edit(document, session, page: page, index: index, name: name, change) }
        let target = try input.string("id").map { try _ContentTarget($0, in: session, page: page) }
        var substituted: [String] = []
        let op = try input.string("op")
        if op == "delete" {
            guard let target else { throw MCPError("id is missing") }
            try edit(String(localized: "Delete")) { content in
                switch target {
                case let .block(block): try ContentEditing.without(block.glyphs, in: content)
                case let .image(image): try ContentEditing.delete(image, in: content)
                }
            }
        } else if let op {
            throw MCPError("unknown op \(op)")
        } else {
            switch target {
            case let .block(block):
                let text = try input.string("text")
                if input.has("find"), text == nil { throw MCPError("find needs text") }
                let point = try input.point("point")
                guard text != nil || point != nil || input.has("width") else {
                    throw MCPError("pass text, point or width")
                }
                if ["font", "size", "color", "Q", "path", "Rect"].contains(where: input.has) {
                    throw MCPError("a block only takes text, find, point and width")
                }
                let replaced = try text.map { try _replaced(block, find: input.string("find"), with: $0) } ?? block.attributed()
                substituted += _substitutions([(replaced, block)])
                var place = ContentTextFlow.placement(of: block)
                if let width = try input.number("width") { place.width = CGFloat(width) }
                if let point {
                    let rect = block.frame.applying(block.toPage)
                    let shift = CGSize(width: point.x - rect.minX, height: point.y - rect.maxY).applying(block.toPage.inverted())
                    place.left += shift.width
                    place.top += shift.height
                }
                try edit(text == nil && point != nil ? String(localized: "Move") : String(localized: "Edit Text")) { content in
                    try ContentEditing.text(replaced, replacing: block, in: content, at: place)
                }
            case let .image(image):
                if ["path", "Rect", "Alt"].filter(input.has).count > 1 { throw MCPError("pass only one of path, Rect and Alt") }
                if let path = try input.string("path") {
                    let picked = try _picture(path)
                    try edit(String(localized: "Replace Image")) { content in
                        try ContentImageTool.replace(image, with: picked, on: page, in: content)
                    }
                } else if let rect = try input.rect("Rect") {
                    let name = rect.size == image.frame.size ? String(localized: "Move") : String(localized: "Resize")
                    try edit(name) { content in try ContentEditing.move(image, to: rect, in: content) }
                } else if let alt = try input.string("Alt") {
                    guard image.key.usage.isEmpty else { throw MCPError("the image is inside a form XObject and cannot be tagged") }
                    try edit(String(localized: "Alternate Text")) { content in try _tag(image, alt: alt, on: page, in: content) }
                } else {
                    throw MCPError("pass path, Rect or Alt")
                }
            case nil:
                if let find = try input.string("find") {
                    guard let text = try input.string("text") else { throw MCPError("find needs text") }
                    let found = session.blocks(of: page).filter { $0.attributed().string.contains(find) }
                    guard !found.isEmpty else { throw MCPError("\"\(find)\" not found on page \(index)") }
                    let edits = try found.map { (text: try _replaced($0, find: find, with: text), block: Optional($0), place: ContentTextFlow.placement(of: $0)) }
                    substituted += _substitutions(edits.compactMap { edit in edit.block.map { (edit.text, $0) } })
                    try edit(String(localized: "Edit Text")) { content in try ContentEditing.texts(edits, in: content) }
                } else if input.has("text") || input.has("path") {
                    let addition = try _addition(input, on: page, among: session.blocks(of: page))
                    substituted += addition.substituted
                    try edit(addition.name, addition.change)
                }
            }
        }
        guard let now = session.content(of: page) else { throw MCPError("cannot read the content of page \(index)") }
        let listing = _listing(session, now, page: page, index: index, document: document)
        return .json(substituted.isEmpty ? listing : listing.merging(["substituted": .array(Array(Set(substituted)).sorted().map(JSON.string))]))
    }

    @MainActor
    private static func _addition(_ input: MCPInput, on page: Page, among blocks: [ContentTextBlock]) throws -> (name: String, substituted: [String], change: (PageContent) throws -> Void) {
        if let text = try input.string("text") {
            guard !text.isEmpty else { throw MCPError("text is empty") }
            let (added, embedded) = try _styled(text, input, among: blocks)
            let substituted = try input.string("font").map { name in
                _notes(embedded.map { FontSubstitution.found(in: added, fonts: [$0]) } ?? FontSubstitution.found(in: added, requested: name))
            } ?? []
            guard let point = try input.point("point") else { throw MCPError("point is missing") }
            var place = TextPlacement(from: point, to: point, on: page)
            place.width = try input.number("width").map { CGFloat($0) }
            return (String(localized: "Add Text"), substituted, { content in try ContentEditing.text(added, replacing: nil, in: content, at: place) })
        }
        let path = try input.required("path", "a string", \.string)
        guard let rect = try input.rect("Rect") else { throw MCPError("Rect is missing") }
        let picked = try _picture(path)
        return (String(localized: "Add Image"), [], { content in
            try ContentImageTool.insert(picked, in: rect, at: CGPoint(x: rect.midX, y: rect.midY), on: page, in: content)
        })
    }

    @MainActor
    private static func _edit(
        _ document: MCPDocument,
        _ session: ContentsSession,
        page: Page,
        index: Int,
        name: String,
        _ change: (PageContent) throws -> Void
    ) throws {
        do {
            try document.perform(name) { _ in try session.edit(on: page, name: name, change) }
        } catch {
            throw MCPError("\(name) failed on page \(index): \(error.localizedDescription)")
        }
    }

    @MainActor
    private static func _listing(_ session: ContentsSession, _ content: PageContent, page: Page, index: Int, document: MCPDocument) -> JSON {
        let revision = _ContentTarget.stamp(page)
        let blocks = _ContentTarget.ordered(session.blocks(of: page)).enumerated().map { number, block -> JSON in
            var out: [String: JSON] = [
                "id": .string("t\(number)@\(revision)"),
                "Rect": PDFValue.rect(block.frame.applying(block.toPage)).plain,
                "text": .string(block.attributed().string)
            ]
            if let glyph = block.glyphs.first {
                out["font"] = .string(glyph.font.name)
                out["size"] = .number((glyph.size * 10).rounded() / 10)
                out["color"] = .array((glyph.color.components ?? []).dropLast().map { .number(($0 * 1000).rounded() / 1000) })
            }
            if block.angle != 0 { out["angle"] = .number((block.angle * 180 / .pi * 10).rounded() / 10) }
            return .object(out)
        }
        let images = content.images.enumerated().map { number, image -> JSON in
            var out: [String: JSON] = [
                "id": .string("i\(number)@\(revision)"),
                "Rect": PDFValue.rect(image.frame).plain,
                "Width": .number(Double(image.pixels.width)),
                "Height": .number(Double(image.pixels.height))
            ]
            if case let .ref(num, _) = image.ref { out["obj"] = .integer(num) }
            if let mcid = image.mcid, let element = _element(mcid, on: page) {
                out["Alt"] = page.store.resolve(page.store.dict(element)["Alt"]).text.map(JSON.string) ?? .null
                out["StructElem"] = element.ref.map { .integer($0) } ?? .null
            }
            return .object(out)
        }
        return ["document": .string(document.name), "page": .integer(index), "blocks": .array(blocks), "images": .array(images)]
    }

    @MainActor
    private static func _substitutions(_ edits: [(text: NSAttributedString, block: ContentTextBlock)]) -> [String] {
        edits.flatMap { _notes(FontSubstitution.found(in: $0.text, fonts: $0.block.glyphs.map(\.font))) }
    }

    private static func _notes(_ found: [FontSubstitution]) -> [String] {
        found.map { "\($0.font) drawn as \($0.substitute): \($0.reason.title)" }
    }

    private static func _unique(_ fonts: [ContentFont]) -> [ContentFont] {
        var seen = Set<ObjectIdentifier>()
        return fonts.filter { seen.insert(ObjectIdentifier($0)).inserted }
    }

    @MainActor
    private static func _replaced(_ block: ContentTextBlock, find: String?, with text: String) throws -> NSAttributedString {
        let out = NSMutableAttributedString(attributedString: block.attributed())
        let whole = NSRange(location: 0, length: out.length)
        let ranges = try find.map { find in
            let found = (out.string as NSString).ranges(of: find, options: [])
            guard !found.isEmpty else { throw MCPError("\"\(find)\" not found in \"\(out.string)\"") }
            return found
        } ?? [whole]
        for range in ranges.reversed() {
            out.replaceCharacters(in: range, with: text)
        }
        return out
    }

    @MainActor
    private static func _styled(_ text: String, _ input: MCPInput, among blocks: [ContentTextBlock]) throws -> (text: NSAttributedString, embedded: ContentFont?) {
        var style = ContentTextStyle.stored
        var found: ContentFont?
        let size = try input.number("size").map { CGFloat($0) } ?? style.font.pointSize
        guard size > 0 else { throw MCPError("size must be greater than 0") }
        if let name = try input.string("font") {
            let named = _unique(blocks.flatMap(\.glyphs).map(\.font).filter { $0.name == FontResolver.unprefixed(name) })
            found = named.first { $0.embedded(size: size).map { FontResolver.canDisplay(text, with: $0 as PlatformFont) } == true } ?? named.first
            style.font = found.map { ContentTextLayout.font(for: $0, size: size, text: text) } ?? FontResolver.font(named: name, size: size) ?? style.font.withSize(size)
        } else {
            style.font = style.font.withSize(size)
        }
        if let color = try input.color("color") { style.color = color.platform }
        if let q = try input.quadding() {
            style.alignment = FreeTextLayout.quadding[q].ns
        }
        return (NSAttributedString(string: text, attributes: style.attributes), found)
    }

    @MainActor
    private static func _element(_ mcid: Int, on page: Page) -> PDFValue? {
        let store = page.store
        guard let key = store.resolve(store.dict(page.ref)["StructParents"]).int,
              let parents = store.dict(store.catalog["StructTreeRoot"])["ParentTree"] else { return nil }
        let marked = store.array(PDFTree<Int>(store: store, root: parents).value(for: key))
        return marked.indices.contains(mcid) && marked[mcid].ref != nil ? marked[mcid] : nil
    }

    @MainActor
    private static func _tag(_ image: ContentImage, alt: String, on page: Page, in content: PageContent) throws {
        let store = page.store
        guard let catalog = store.root else { throw MCPError("the document has no catalog") }
        if let mcid = image.mcid, let element = _element(mcid, on: page) {
            guard store.resolve(store.dict(element)["S"]).name == "Figure" else {
                throw MCPError("the image is already tagged as \(store.resolve(store.dict(element)["S"]).name ?? "") (obj \(element.ref ?? 0))")
            }
            return store.update(element) { $0["Alt"] = .text(alt) }
        }
        let current = store.catalog["StructTreeRoot"]
        let root = current.flatMap { $0.ref == nil ? nil : $0 } ?? store.add(current.map { store.resolve($0) } ?? .dict(["Type": .name("StructTreeRoot")]))
        var tree = store.dict(root)
        var entries = tree["ParentTree"].map { PDFTree<Int>(store: store, root: $0).all } ?? []
        let key = store.resolve(store.dict(page.ref)["StructParents"]).int ?? max(store.resolve(tree["ParentTreeNextKey"]).int ?? 0, (entries.map(\.key).max() ?? -1) + 1)
        let slot = entries.firstIndex { $0.key == key }
        var marked = slot.map { store.array(entries[$0].value) } ?? []
        let mcid = image.mcid ?? max(marked.count, (content.mcids.max() ?? -1) + 1)
        marked += Array(repeating: .null, count: max(0, mcid + 1 - marked.count))
        let element = store.add(.dict([
            "Type": .name("StructElem"), "S": .name("Figure"), "P": root, "Pg": page.ref, "K": .int(mcid), "Alt": .text(alt)
        ]))
        if image.mcid == nil {
            var builder = PageBuilder(content)
            builder.wrapped[image.key] = (Data("/Figure <</MCID \(mcid)>> BDC\n".utf8), Data("\nEMC".utf8))
            try builder.build()
        }
        marked[mcid] = element
        if let slot { entries[slot].value = .array(marked) } else { entries.append((key, .array(marked))) }
        let node = PDFTree<Int>.node(entries)
        if let num = tree["ParentTree"]?.ref { store.set(num, node) } else { tree["ParentTree"] = store.add(node) }
        let kids = tree["K"].map { store.resolve($0).array ?? [$0] } ?? []
        tree["K"] = .array(kids + [element])
        tree["ParentTreeNextKey"] = .int(max(key + 1, store.resolve(tree["ParentTreeNextKey"]).int ?? 0))
        if let num = root.ref { store.set(num, .dict(tree)) }
        store.update(page.ref) { $0["StructParents"] = .int(key) }
        store.update(catalog) { $0["StructTreeRoot"] = root }
    }

    @MainActor
    private static func _picture(_ path: String) throws -> (image: CGImage, size: CGSize) {
        guard let picked = try PlatformImage(data: MCPDocument.read(path)).flatMap(ContentClipboard.picture) else {
            throw MCPError("\(MCPDocument.standard(path).lastPathComponent) is not an image")
        }
        return picked
    }
}

private enum _ContentTarget {
    case block(ContentTextBlock)
    case image(ContentImage)

    @MainActor
    init(_ id: String, in session: ContentsSession, page: Page) throws {
        let revision = Self.stamp(page)
        let parts = id.split(separator: "@")
        guard parts.count == 2, let kind = parts[0].first, let number = Int(parts[0].dropFirst()) else {
            throw MCPError("invalid id \(id), should be like t0@\(revision)")
        }
        guard parts[1] == revision else {
            throw MCPError("\(id) is outdated because the page has changed, list it again")
        }
        switch kind {
        case "t":
            let blocks = Self.ordered(session.blocks(of: page))
            guard blocks.indices.contains(number) else { throw MCPError("\(id) does not exist (\(blocks.count) blocks)") }
            self = .block(blocks[number])
        case "i":
            let images = session.content(of: page)?.images ?? []
            guard images.indices.contains(number) else { throw MCPError("\(id) does not exist (\(images.count) images)") }
            self = .image(images[number])
        default:
            throw MCPError("invalid id \(id), should start with t or i")
        }
    }

    static func stamp(_ page: Page) -> String {
        var hasher = Hasher()
        for value in [page.dict["Contents"], page.dict["Resources"]] {
            var queue: [Int] = []
            value?.refs(into: &queue)
            hasher.combine(value?.serialized)
            for num in queue { hasher.combine(page.store.object(num)?.serialized) }
        }
        return String(UInt(bitPattern: hasher.finalize()) % 1_000_000, radix: 36)
    }

    static func ordered(_ blocks: [ContentTextBlock]) -> [ContentTextBlock] {
        let placed: [(block: ContentTextBlock, box: CGRect)] = blocks.map { ($0, $0.frame.applying($0.toPage)) }
        return placed.sorted { $0.box.maxY > $1.box.maxY || $0.box.maxY == $1.box.maxY && $0.box.minX < $1.box.minX }.map(\.block)
    }
}
