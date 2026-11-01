import PDFKit
import UniformTypeIdentifiers

struct AnnotationSummary {
    enum Format: CaseIterable {
        case html, text, markdown

        var type: UTType {
            switch self {
            case .html: .html
            case .text: .plainText
            case .markdown: UTType(filenameExtension: "md") ?? .plainText
            }
        }
    }

    struct Item {
        let style: String?
        let quote: String?
        let note: String?
        let page: Int
        let details: String?
    }

    struct Group {
        let title: String?
        var items: [Item]
    }

    private static let styles = ["Highlight": "highlight", "Underline": "underline", "StrikeOut": "strikethrough"]

    let title: String
    let groups: [Group]

    init?(document: PDFDocument, name: String) {
        let sections = Self._sections(of: document)
        var groups: [Group] = []
        for index in 0 ..< document.pageCount {
            guard let page = document.page(at: index) else { continue }
            let annotations = page.annotations
                .filter { Self.styles[$0.type ?? ""] != nil || $0.type == "FreeText" || $0.type == "Text" }
                .sorted { ($0.bounds.maxY, -$0.bounds.minX) > ($1.bounds.maxY, -$1.bounds.minX) }
            for annotation in annotations {
                guard let item = Self._item(annotation, on: page, index: index) else { continue }
                let title = sections.last { $0.page <= index }?.title
                if let last = groups.last, last.title == title {
                    groups[groups.count - 1].items.append(item)
                } else {
                    groups.append(Group(title: title, items: [item]))
                }
            }
        }
        guard !groups.isEmpty else { return nil }
        title = String(localized: "Annotation Summary of \(name).")
        self.groups = groups
    }

    func render(_ format: Format) -> String {
        switch format {
        case .text: _text
        case .markdown: _markdown
        case .html: _html
        }
    }

    private var _text: String {
        var out = title + "\n"
        for group in groups {
            if let title = group.title { out += "\n" + title + "\n" }
            for item in group.items {
                out += "\n" + [item.quote, item.note, Self._footer(item)].compactMap(\.self).joined(separator: "\n") + "\n"
            }
        }
        return out
    }

    private var _markdown: String {
        var out = "# \(title)\n"
        for group in groups {
            if let title = group.title { out += "\n## \(title)\n" }
            for item in group.items {
                if let quote = item.quote { out += "\n> " + quote.replacingOccurrences(of: "\n", with: "\n> ") + "\n" }
                if let note = item.note { out += "\n" + note + "\n" }
                out += "\n *\(Self._footer(item))* \n"
            }
        }
        return out
    }

    private var _html: String {
        var out = """
        <!DOCTYPE html>
        <html><head><meta charset="utf-8"><title>\(Self._escape(title))</title><style>
        body { font-family: "Helvetica Neue", Helvetica, Arial, sans-serif; color: rgb(34, 34, 34); }
        .row.by-date > .text { display: inline-block; margin: 0; color: rgba(34, 34, 34, 0.5); font-size: 0.875em; }
        .row.by-date > .text.dateAndAuthor { float: right; }
        span.highlight { background-color: rgb(252, 245, 164); }
        span.underline { text-decoration-line: underline; text-decoration-color: rgb(222, 24, 31); }
        span.strikethrough { text-decoration-line: line-through; text-decoration-color: rgb(222, 24, 31); }
        </style></head><body><div class="content">
        <h1>\(Self._escape(title))</h1>

        """
        for group in groups {
            if let title = group.title { out += "<h2>\(Self._escape(title))</h2>\n" }
            for item in group.items {
                if let quote = item.quote {
                    out += "<div class=\"row\"><p class=\"text\"><span class=\"\(item.style ?? "")\">\(Self._escape(quote))</span></p></div>\n"
                }
                if let note = item.note { out += "<div class=\"row\"><p class=\"text\">\(Self._escape(note))</p></div>\n" }
                out += "<div class=\"row by-date\"><p class=\"text page\">\(Self._page(item))</p><p class=\"text dateAndAuthor\">\(Self._escape(item.details ?? ""))</p></div>\n"
            }
        }
        return out + "</div></body></html>\n"
    }

    private static func _item(_ annotation: PDFAnnotation, on page: PDFPage, index: Int) -> Item? {
        let style = styles[annotation.type ?? ""]
        let quote = style == nil ? nil : _marked(annotation, on: page)
        let note = annotation.contents.flatMap { $0.isEmpty ? nil : $0 }
        guard quote != nil || note != nil else { return nil }
        let date = annotation.modificationDate?.formatted(date: .abbreviated, time: .shortened)
        let details = [annotation.userName, date].compactMap(\.self).joined(separator: ", ")
        return Item(style: style, quote: quote, note: note, page: index + 1, details: details.isEmpty ? nil : details)
    }

    private static func _marked(_ annotation: PDFAnnotation, on page: PDFPage) -> String? {
        let origin = annotation.bounds.origin
        let points = annotation.quadrilateralPoints?.map { CGPoint(x: $0.pointValue.x + origin.x, y: $0.pointValue.y + origin.y) } ?? []
        let rects = stride(from: 0, to: points.count - 3, by: 4).map { start in
            let quad = points[start ..< start + 4]
            let xs = quad.map(\.x), ys = quad.map(\.y)
            return CGRect(
                x: xs.min() ?? 0,
                y: ys.min() ?? 0,
                width: (xs.max() ?? 0) - (xs.min() ?? 0),
                height: (ys.max() ?? 0) - (ys.min() ?? 0)
            )
        }
        let text = (rects.isEmpty ? [annotation.bounds] : rects)
            .compactMap { page.selection(for: $0)?.string?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return text.isEmpty ? nil : text
    }

    private static func _sections(of document: PDFDocument) -> [(page: Int, title: String)] {
        var sections: [(page: Int, title: String)] = []
        func walk(_ item: PDFOutline) {
            for index in 0 ..< item.numberOfChildren {
                guard let child = item.child(at: index) else { continue }
                if let page = (child.destination ?? (child.action as? PDFActionGoTo)?.destination)?.page {
                    sections.append((document.index(for: page), child.label ?? ""))
                }
                walk(child)
            }
        }
        if let root = document.outlineRoot { walk(root) }
        return sections.enumerated().sorted { ($0.element.page, $0.offset) < ($1.element.page, $1.offset) }.map(\.element)
    }

    private static func _page(_ item: Item) -> String {
        String(localized: "page \(item.page)")
    }

    private static func _footer(_ item: Item) -> String {
        [_page(item), item.details].compactMap(\.self).joined(separator: " · ")
    }

    private static func _escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}
