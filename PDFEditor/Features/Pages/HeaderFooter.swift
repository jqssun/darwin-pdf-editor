#if os(macOS)
import AppKit
#else
import UIKit
#endif

enum HeaderFooter {
    enum Mode: CaseIterable {
        case numbers
        case bates
        case text

        var marks: Set<Mark> {
            switch self {
            case .numbers: [.pageNum]
            case .bates: [.bates]
            case .text: [.header, .footer]
            }
        }

        func found(in present: Set<Mark>) -> Bool {
            !present.isDisjoint(with: marks)
        }

        func title(editing: Bool) -> String {
            switch (self, editing) {
            case (.numbers, false): String(localized: "Add Page Numbers")
            case (.numbers, true): String(localized: "Edit Page Numbers")
            case (.bates, false): String(localized: "Add Bates Numbers")
            case (.bates, true): String(localized: "Edit Bates Numbers")
            case (.text, false): String(localized: "Add Text")
            case (.text, true): String(localized: "Edit Text")
            }
        }

        var removal: String {
            switch self {
            case .numbers: String(localized: "Remove Page Numbers")
            case .bates: String(localized: "Remove Bates Numbers")
            case .text: String(localized: "Remove Header and Footer Text")
            }
        }
    }

    enum Mark: String, CaseIterable {
        case pageNum = "PageNum"
        case bates = "Bates"
        case header = "Header"
        case footer = "Footer"
    }

    struct Insets: Codable, Equatable {
        var top = 15.0
        var left = 15.0
        var bottom = 15.0
        var right = 15.0
    }

    struct Style: Codable, Equatable {
        static let key = "PDFEditor.pages.headerFooter"

        var font: String
        var size: Double
        var color = RGBA.black
        var top = true
        var alignment = TextAlign.left
        var margins = Insets()

        static var stored: Style {
            if let data = UserDefaults.standard.data(forKey: key), let saved = try? JSONDecoder().decode(Style.self, from: data) {
                return saved
            }
            let font = ContentTextStyle.stored.font
            return Style(font: font.fontName, size: font.pointSize)
        }

        func store() {
            UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: Self.key)
        }

        var platformFont: PlatformFont {
            PlatformFont(name: font, size: size) ?? .systemFont(ofSize: size)
        }

        var attached: [String] {
            [top ? "Top" : "Bottom"] + (alignment == .left ? ["Left"] : alignment == .right ? ["Right"] : [])
        }

        func text(_ string: String) -> NSAttributedString {
            NSAttributedString(string: string, attributes: [
                .font: platformFont, .foregroundColor: color.platform, .paragraphStyle: NSParagraphStyle.default.aligned(alignment.ns)
            ])
        }

        func placement(of text: NSAttributedString, on page: Page) -> (place: TextPlacement, box: CGRect) {
            let angle = CGFloat(page.rotation) * .pi / 180
            let frame = page.cropBox.applying(CGAffineTransform(rotationAngle: -angle))
            let wrap = ContentEditing.size(of: text, width: nil).width > frame.width ? frame.width : nil
            let size = ContentEditing.size(of: text, width: wrap)
            let mm: CGFloat = 72 / 25.4
            let y = top ? margins.top * mm : frame.height - size.height - margins.bottom * mm
            let (x, width): (CGFloat, CGFloat) = switch alignment {
            case .center, .justify: (0, frame.width)
            case .right: (frame.width - size.width - margins.right * mm, size.width)
            case .left: (margins.left * mm, size.width)
            }
            let rect = CGRect(x: frame.minX + x, y: frame.maxY - y - size.height, width: width, height: size.height)
            let place = TextPlacement(left: rect.minX, top: rect.maxY, width: width, angle: angle)
            return (place, rect.applying(CGAffineTransform(rotationAngle: angle)))
        }
    }

    struct Format: Equatable {
        var style = PageLabel.Style.decimal
        var prefix = ""
        var suffix = ""
        var digits = 0
        var start = 1
        var count = false

        func text(_ number: Int, of total: Int) -> String {
            prefix + (count ? String(localized: "\(_padded(number)) of \(_padded(total))") : _padded(number)) + suffix
        }

        private func _padded(_ number: Int) -> String {
            let text = style.format(number)
            return String(repeating: style == .decimal ? "0" : " ", count: max(digits - text.count, 0)) + text
        }
    }

    struct Job: Equatable {
        var mode: Mode
        var style: Style
        var format = Format()
        var text = ""
        var replace = false

        var mark: Mark {
            switch mode {
            case .numbers: .pageNum
            case .bates: .bates
            case .text: style.top ? .header : .footer
            }
        }

        func label(at index: Int, first: Int, count: Int) -> String {
            mode == .text ? text : format.text(format.start + index - first, of: format.start + count - 1 - first)
        }

        func title(editing present: Set<Mark>) -> String {
            (mode == .bates ? .numbers : mode).title(editing: mode.found(in: present))
        }

        func replaces(_ old: Found) -> Bool {
            switch mode {
            case .numbers, .bates: Mode.numbers.marks.union(Mode.bates.marks).contains(old.mark)
            case .text: replace && Mode.text.marks.contains(old.mark) && old.attached == Set(style.attached)
            }
        }
    }

    struct Found {
        let ops: [OpKey]
        let mark: Mark
        let attached: Set<String>
        let text: String?
    }

    static func apply(_ job: Job, to indices: [Int], in doc: Doc) throws {
        guard let first = indices.first else { return }
        for index in indices {
            guard let page = doc.page(at: index) else { continue }
            try write(job, label: job.label(at: index, first: first, count: doc.pageCount), on: page)
        }
    }

    static func write(_ job: Job, label: String, on page: Page) throws {
        let content = try PageContent(page: page)
        var builder = PageBuilder(content)
        for old in marks(in: content) where job.replaces(old) {
            builder.dropped.formUnion(old.ops)
        }
        let text = job.style.text(label)
        let (place, box) = job.style.placement(of: text, on: page)
        let properties: [String: PDFValue] = [
            "Type": .name("Pagination"), "Subtype": .name(job.mark.rawValue), "Attached": .array(job.style.attached.map(PDFValue.name)),
            "BBox": .rect(box), "ActualText": .text(label)
        ]
        var out = PDFValue.name("Artifact").serialized
        out.append(0x20)
        PDFValue.dict(properties).write(to: &out)
        out.append(contentsOf: Array(" BDC\n".utf8))
        try out.append(ContentEditing.drawn(text, at: place, into: &builder))
        out.append(contentsOf: Array("EMC\n".utf8))
        builder.appended = out
        try builder.build()
    }

    static func remove(_ gone: Set<Mark>, from doc: Doc) throws {
        for page in doc.pages where !marks(on: page).isDisjoint(with: gone) {
            let content = try PageContent(page: page)
            var builder = PageBuilder(content)
            for old in marks(in: content) where gone.contains(old.mark) {
                builder.dropped.formUnion(old.ops)
            }
            try builder.build()
        }
    }

    static func marks(in doc: Doc) -> Set<Mark> {
        doc.pages.reduce(into: []) { $0.formUnion(marks(on: $1)) }
    }

    static func marks(on page: Page) -> Set<Mark> {
        guard let data = try? PageContent.data(of: page.attribute("Contents"), in: page.store),
              let ops = try? ContentStream.ops(data) else { return [] }
        return Set(_marks(ops, resources: page.resources, store: page.store).map(\.mark))
    }

    static func marks(in content: PageContent) -> [Found] {
        guard let stream = content.streams[[]] else { return [] }
        return _marks(stream.ops, resources: stream.resources, store: content.store)
    }

    private static func _marks(_ ops: [ContentOp], resources: [String: PDFValue], store: PDFObjects) -> [Found] {
        var out: [Found] = []
        var open: [(start: Int, found: (mark: Mark, attached: Set<String>, text: String?)?)] = []
        for (index, op) in ops.enumerated() {
            switch op.name {
            case "BMC":
                open.append((index, nil))
            case "BDC":
                open.append((index, op.operands.first?.name == "Artifact" ? _pagination(op.operands.last, resources, store) : nil))
            case "EMC":
                guard let last = open.popLast(), let found = last.found else { continue }
                out.append(Found(ops: (last.start ... index).map { OpKey(usage: [], op: $0) }, mark: found.mark, attached: found.attached, text: found.text))
            default:
                break
            }
        }
        return out
    }

    private static func _pagination(_ operand: PDFValue?, _ resources: [String: PDFValue], _ store: PDFObjects)
        -> (mark: Mark, attached: Set<String>, text: String?)?
    {
        let info = operand?.name.map { store.dict(store.dict(resources["Properties"])[$0]) } ?? store.dict(operand)
        guard store.resolve(info["Type"]).name == "Pagination", let mark = store.resolve(info["Subtype"]).name.flatMap(Mark.init) else {
            return nil
        }
        return (mark, Set(store.array(info["Attached"]).compactMap { store.resolve($0).name }), store.resolve(info["ActualText"]).text)
    }
}

@MainActor
final class HeaderFooterTool: PointerBacked, ObservableObject {
    static let recentsKey = "PDFEditor.pages.recentTexts"

    unowned let editor: DocumentEditor
    @Published var job = HeaderFooter.Job(mode: .numbers, style: .stored) {
        didSet { if job.style != oldValue.style { job.style.store() } }
    }

    @Published private(set) var recents = UserDefaults.standard.stringArray(forKey: recentsKey) ?? []
    private var cache = PageCache<Set<HeaderFooter.Mark>>()

    init(editor: DocumentEditor) {
        self.editor = editor
    }

    var pointer: PointerTool {
        editor.pointer
    }

    var marks: Set<HeaderFooter.Mark> {
        editor.doc.pages.reduce(into: []) { $0.formUnion(_marks($1)) }
    }

    func apply(to pages: [Int]) {
        let job = job, doc = editor.doc
        let name = job.title(editing: marks)
        if job.mode == .text {
            recents = [job.text] + recents.filter { $0 != job.text }
            UserDefaults.standard.set(recents, forKey: Self.recentsKey)
        }
        _perform(name) { try HeaderFooter.apply(job, to: pages, in: doc) }
    }

    func remove(_ mode: HeaderFooter.Mode) {
        let doc = editor.doc
        _perform(mode.removal) { try HeaderFooter.remove(mode.marks, from: doc) }
    }

    func clearRecents() {
        recents = []
        UserDefaults.standard.removeObject(forKey: Self.recentsKey)
    }

    private func _perform(_ name: String, _ body: @escaping () throws -> Void) {
        DigitalSigning.confirmChange(editor) { [editor] in
            do {
                try editor.perform(name, body)
            } catch {
                Platform.beep()
            }
        }
    }

    private func _marks(_ page: Page) -> Set<HeaderFooter.Mark> {
        if let known = cache[page] { return known }
        let found = HeaderFooter.marks(on: page)
        cache[page] = found
        return found
    }
}
