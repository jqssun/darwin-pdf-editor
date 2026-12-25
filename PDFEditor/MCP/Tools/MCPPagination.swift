import Foundation

extension MCPTool {
    static let pagination = MCPTool(
        name: "Pagination",
        description: """
        Page numbers, Bates numbers, headers and footers. Lists what is there, or adds one if you pass a Subtype.

        Numbers start at St and replace the page and Bates numbers already on those pages. P ABC with digits 6 gives ABC000001. \
        Position, font, margins etc. default to what was last used in the app.

        op delete removes a Subtype from the whole document.
        """,
        input: MCPSchema.object(MCPLabels.pagination.properties.merging([
            "op": MCPSchema.string(oneOf: ["delete"]),
            "Attached": MCPSchema.array(MCPSchema.string(oneOf: ["Top", "Bottom", "Left", "Right"]),
                                        "e.g. [\"Bottom\", \"Right\"], or only [\"Bottom\"] for the center. Headers are always at the top, footers at the bottom"),
            "Subtype": MCPSchema.string("what to add, or to remove with op delete", oneOf: HeaderFooter.Mark.allCases.map(\.rawValue)),
            "page": MCPSchema.page,
            "pages": MCPSchema.array(["type": "integer"], "default: all. The first one gets St"),
            "text": MCPSchema.string("for Header and Footer"),
            "font": MCPSchema.string("PostScript name, e.g. Helvetica-Bold"),
            "size": MCPSchema.number(),
            "color": MCPSchema.color(),
            "margins": MCPSchema.array(["type": "number"], "[top left bottom right] in points", count: 4),
            "suffix": MCPSchema.string(),
            "digits": MCPSchema.integer("zero-padded to this many digits"),
            "total": MCPSchema.boolean("\"3 of 10\" instead of \"3\""),
            "replace": MCPSchema.boolean("replace the header or footer that is in this position"),
            "cursor": MCPSchema.cursor
        ]) { $1 })
    ) { document, input in
        let doc = try document.editor().doc
        guard let subtype = try input.string("Subtype") else {
            guard !input.has("op") else { throw MCPError("Subtype is missing") }
            return try .json(MCPPagination.read(document, doc, document.pages(input), from: input.cursor()))
        }
        try input.refuseCursor()
        guard let mark = HeaderFooter.Mark(rawValue: subtype) else { throw MCPError("Subtype must be one of \(HeaderFooter.Mark.allCases.map(\.rawValue).joined(separator: ", "))") }
        switch try input.string("op") {
        case "delete":
            let mode = HeaderFooter.Mode.allCases.first { $0.marks.contains(mark) } ?? .text
            try document.perform(mode.removal) { _ in try HeaderFooter.remove([mark], from: doc) }
            return .json(MCPPagination.read(document, doc, doc.pages.indices))
        case nil:
            let indices = try document.pages(input)
            let job = try MCPPagination.job(mark, input, store: doc.store)
            try document.perform(job.title(editing: HeaderFooter.marks(in: doc))) { _ in try HeaderFooter.apply(job, to: indices, in: doc) }
            return .json(MCPPagination.read(document, doc, indices).merging(MCPPagination.style(job.style)))
        case let op?:
            throw MCPError("unknown op \(op)")
        }
    }
}

@MainActor
enum MCPPagination {
    static func job(_ mark: HeaderFooter.Mark, _ input: MCPInput, store: PDFStore) throws -> HeaderFooter.Job {
        var style = HeaderFooter.Style.stored
        if let edges = try input.value("Attached", "an array of Top, Bottom, Left, Right", \.strings).map(Set.init) {
            guard edges.isSubset(of: ["Top", "Bottom", "Left", "Right"]), !edges.isSuperset(of: ["Top", "Bottom"]), !edges.isSuperset(of: ["Left", "Right"]) else {
                throw MCPError("Attached takes Top or Bottom, and Left or Right")
            }
            if mark == .header && edges.contains("Bottom") || mark == .footer && edges.contains("Top") {
                throw MCPError("\(mark.rawValue) cannot be at the \(mark == .header ? "bottom" : "top")")
            }
            if edges.contains("Top") { style.top = true }
            if edges.contains("Bottom") { style.top = false }
            style.alignment = edges.contains("Left") ? .left : edges.contains("Right") ? .right : .center
        }
        if mark == .header { style.top = true }
        if mark == .footer { style.top = false }
        if let font = try input.string("font") {
            guard PlatformFont(name: font, size: 12) != nil else { throw MCPError("font \(font) is not installed") }
            style.font = font
        }
        if let size = try input.number("size") {
            guard size > 0 else { throw MCPError("size must be greater than 0") }
            style.size = size
        }
        if let color = try input.color("color") { style.color = color }
        if let margins = try input.numbers("margins") {
            guard margins.count == 4, margins.allSatisfy({ $0 >= 0 }) else { throw MCPError("margins must be [top left bottom right], not negative") }
            let mm = margins.map { $0 * 25.4 / 72 }
            style.margins = HeaderFooter.Insets(top: mm[0], left: mm[1], bottom: mm[2], right: mm[3])
        }
        var entries: [String: PDFValue] = [:]
        try MCPLabels.pagination.apply(input, to: { entries[$0] = $1 }, in: store)
        var format = HeaderFooter.Format()
        format.style = entries["S"]?.name.flatMap(PageLabel.Style.init) ?? .decimal
        format.prefix = entries["P"]?.text ?? ""
        format.start = entries["St"]?.int ?? 1
        format.suffix = try input.string("suffix") ?? ""
        format.digits = try input.int("digits") ?? 0
        format.count = try input.bool("total") ?? false
        let mode: HeaderFooter.Mode = switch mark {
        case .pageNum: .numbers
        case .bates: .bates
        case .header, .footer: .text
        }
        let text = try input.string("text") ?? ""
        if mode == .text, text.isEmpty { throw MCPError("text is missing") }
        return HeaderFooter.Job(mode: mode, style: style, format: format, text: text, replace: try input.bool("replace") ?? false)
    }

    static func style(_ style: HeaderFooter.Style) -> [String: JSON] {
        let m = style.margins
        return [
            "font": .string(style.font), "size": .number(style.size), "color": style.color.pdf?.plain ?? .null,
            "margins": .array([m.top, m.left, m.bottom, m.right].map { .number(($0 * 7200 / 25.4).rounded() / 100) })
        ]
    }

    static func read(_ document: MCPDocument, _ doc: Doc, _ indices: some Sequence<Int>, from start: Int = 0) -> JSON {
        JSON.object(["document": .string(document.name)]).merging(MCPList.entries("pages", indices, from: start) { index in
            guard let page = doc.page(at: index), let content = try? PageContent(page: page) else { return nil }
            let marks = HeaderFooter.marks(in: content).map { found -> JSON in
                ["Subtype": .string(found.mark.rawValue), "Attached": .array(found.attached.sorted().map(JSON.string)), "ActualText": found.text.map(JSON.string) ?? .null]
            }
            return marks.isEmpty ? nil : ["page": .integer(index), "marks": .array(marks)]
        })
    }
}
