import Foundation

extension MCPTool {
    static let pageResize = MCPTool(
        name: "PageResize",
        description: """
        Scales pages to another paper size, annotations included. Landscape pages stay landscape, an earlier crop is lost. To \
        change the size without scaling, set MediaBox and CropBox with Pages. If you get a nextCursor, use it in the Pages tool \
        with the same pages.
        """,
        input: MCPSchema.object([
            "page": MCPSchema.page,
            "pages": MCPSchema.pages,
            "size": MCPSchema.array(["type": "number"], "[width height], A4 is [595, 842] and US Letter [612, 792]", count: 2)
        ], required: ["size"])
    ) { document, input in
        let doc = try document.editor().doc
        let numbers = try input.required("size", "[width height]", \.numbers)
        guard numbers.count == 2, numbers.allSatisfy({ $0 > 0 }) else { throw MCPError("size must be [width height], greater than 0") }
        let indices = try document.pages(input)
        let pages = indices.compactMap(doc.page(at:))
        try document.perform(String(localized: "Page Resize")) { _ in
            for page in pages {
                try PageResize.resize(page, to: CGSize(width: numbers[0], height: numbers[1]))
            }
        }
        return .json(MCPStructure.pages(document, indices))
    }

    static let scanTool = MCPTool(
        name: "ScanTool",
        description: """
        Tools for scanned pages:
        - enhance: applies filter, flatten and size
        - crop: sets CropBox to the detected content
        - margins: paints over everything outside the detected content
        - split: cuts double pages in two, the right half becomes a new page
        - recognize: OCR as invisible text, takes a few seconds per page. Replaces earlier OCR. Not for pages that already have \
        real text

        filter, flatten and margins need pages that are basically one big image.
        """,
        input: MCPSchema.object([
            "tool": MCPSchema.string(oneOf: ScanTool.allCases.map(\.rawValue)),
            "page": MCPSchema.page,
            "pages": MCPSchema.pages,
            "filter": MCPSchema.string("for enhance, default none", oneOf: MCPScan.filters.map(\.name)),
            "flatten": MCPSchema.boolean("for enhance, straightens skewed or curved pages. Recognized text is lost"),
            "size": MCPSchema.array(["type": "number"], "for enhance, new page size [width height] without scaling", count: 2),
            "color": MCPSchema.color("for margins, default white"),
            "languages": MCPSchema.array(["type": "string"], "for recognize, e.g. [\"en-US\"] (default: as last used in the app)"),
            "level": MCPSchema.string("for recognize (default: as last used in the app)", oneOf: OCRLevel.allCases.map(\.rawValue))
        ], required: ["tool"])
    ) { document, input in
        let editor = try document.editor()
        let doc = editor.doc
        guard let tool = try input.choice("tool", ScanTool.self) else { throw MCPError("tool must be one of \(ScanTool.allCases.map(\.rawValue).joined(separator: ", "))") }
        let indices = try document.pages(input)
        let pages = indices.compactMap(doc.page(at:))
        let settings = try MCPScan.settings(tool, input)
        let fill = try input.color("color") ?? .white
        let results = await PageJob.run(pages, lanes: tool.lanes, work: tool.work(pages, settings: settings))
        let old = Set(doc.pages.map(\.num))
        var applied: PageJob<ScanOutcome>.Results = []
        try document.perform(tool.title) { _ in applied = tool.apply(results, fill: fill.cg) }
        if tool == .enhance { editor.session(ContentsSession.self).scan.enhancer.done(applied) }
        let done = Dictionary(applied.map { ($0.page, $0.result) }) { first, _ in first }
        let report = zip(indices, pages).map { requested, page -> JSON in
            guard let result = done[page], let index = page.index else { return ["page": .integer(requested), "result": "skipped: the page was deleted"] }
            let text: String = switch result {
            case .success(.skip): "skipped: nothing detected"
            case .success: "applied"
            case let .failure(error): "failed: " + error.localizedDescription
            }
            return ["page": .integer(index), "result": .string(text), "CropBox": PDFValue.rect(page.cropBox).plain, "MediaBox": PDFValue.rect(page.mediaBox).plain]
        }
        return .json(["document": .string(document.name), "pageCount": .integer(doc.pageCount), "inserted": .array(doc.pages.enumerated().compactMap { old.contains($0.element.num) ? nil : .integer($0.offset) }), "pages": .array(report)])
    }
}

@MainActor
enum MCPScan {
    nonisolated static let filters: [(name: String, filter: ColorFilter)] = [("none", .none), ("blackAndWhite", .blackAndWhite), ("colorScan", .colorScan)]

    static func settings(_ tool: ScanTool, _ input: MCPInput) throws -> ScanSettings {
        var settings = ScanEngine.stored
        if let level = try input.choice("level", OCRLevel.self) {
            settings.level = level
            settings.languages = ScanEngine.supported(settings.languages, level: level)
        }
        if let languages = try input.value("languages", "an array of language codes", \.strings) {
            let available = TextRecognizer.languages(for: settings.level)
            if let bad = languages.first(where: { !available.contains($0) }) { throw MCPError("language \(bad) is not available at this level (\(available.joined(separator: ", ")))") }
            settings.languages = languages
        }
        if let name = try input.string("filter") {
            guard let filter = filters.first(where: { $0.name == name })?.filter else { throw MCPError("filter must be one of \(filters.map(\.name).joined(separator: ", "))") }
            settings.enhance.filter = filter
        }
        settings.enhance.flatten = try input.bool("flatten") ?? false
        if let size = try input.numbers("size") {
            guard size.count == 2, size.allSatisfy({ $0 > 0 }) else { throw MCPError("size must be [width height], greater than 0") }
            settings.enhance.size = CGSize(width: size[0], height: size[1])
        }
        if tool == .enhance, !settings.enhance.isValid { throw MCPError("enhance needs filter, flatten or size") }
        return settings
    }
}
