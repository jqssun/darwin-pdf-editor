import CoreGraphics
import CoreText
import Foundation
import Vision

enum OCRLevel: String, CaseIterable, Identifiable {
    case fast
    case accurate

    var id: Self {
        self
    }

    var vision: VNRequestTextRecognitionLevel {
        self == .fast ? .fast : .accurate
    }
}

struct RecognizedWord: Equatable {
    let text: String
    let box: CGRect
}

enum TextRecognizer {
    static func languages(for level: OCRLevel) -> [String] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = level.vision
        request.revision = VNRecognizeTextRequest.currentRevision
        let supported = (try? request.supportedRecognitionLanguages()) ?? []
        let preferred = Locale.preferredLanguages.map(_code)
        return supported.enumerated().sorted { lhs, rhs in
            let left = preferred.firstIndex(of: _code(lhs.element)) ?? .max
            let right = preferred.firstIndex(of: _code(rhs.element)) ?? .max
            return left == right ? lhs.offset < rhs.offset : left < right
        }.map(\.element)
    }

    static func name(of language: String) -> String {
        let name = !_scripted(language)
            ? Locale.current.localizedString(forLanguageCode: _code(language))
            : Locale.current.localizedString(forIdentifier: language)
        return (name ?? language).capitalized(with: .current)
    }

    static func recognize(_ image: CGImage, languages: [String], level: OCRLevel) throws -> [[RecognizedWord]] {
        let request = VNRecognizeTextRequest()
        request.revision = VNRecognizeTextRequest.currentRevision
        request.recognitionLevel = level.vision
        request.recognitionLanguages = languages
        request.usesLanguageCorrection = true
        try VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).map(_words).filter { !$0.isEmpty }
    }

    private static func _words(_ observation: VNRecognizedTextObservation) -> [RecognizedWord] {
        guard let candidate = observation.topCandidates(1).first else { return [] }
        let line = candidate.string
        return line.split(whereSeparator: \.isWhitespace).compactMap { word in
            guard let box = try? candidate.boundingBox(for: word.startIndex ..< word.endIndex)?.boundingBox else { return nil }
            return RecognizedWord(text: String(word), box: box)
        }
    }

    private static func _code(_ language: String) -> String {
        Locale(identifier: language).languageID ?? language
    }

    private static func _scripted(_ language: String) -> Bool {
        #if os(iOS)
        guard #available(iOS 16, *) else { return true }
        #endif
        return Locale(identifier: language).language.script != nil
    }
}

struct TextLayer {
    let box: CGRect
    let canvas: Data

    init(_ lines: [[RecognizedWord]], box: CGRect, transform: CGAffineTransform) throws {
        let size = box.applying(transform).size, back = transform.inverted()
        let font = CTFontCreateWithName("Helvetica" as CFString, 1, nil)
        let ascent = CTFontGetAscent(font), descent = CTFontGetDescent(font)
        let drawn = Appearance.canvas(box) { context in
            context.concatenate(back)
            context.setTextDrawingMode(.invisible)
            for word in lines.flatMap(Self._spaced) {
                let rect = CGRect(
                    x: word.box.minX * size.width,
                    y: word.box.minY * size.height,
                    width: word.box.width * size.width,
                    height: word.box.height * size.height
                )
                let line = CTLineCreateWithAttributedString(NSAttributedString(string: word.text, attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): font,
                    NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true
                ]))
                let width = CTLineGetTypographicBounds(line, nil, nil, nil)
                guard width > 0, rect.width > 0, rect.height > 0 else { continue }
                let scaleY = rect.height / (ascent + descent)
                context.saveGState()
                context.translateBy(x: rect.minX, y: rect.minY + descent * scaleY)
                context.scaleBy(x: rect.width / width, y: scaleY)
                context.textMatrix = .identity
                context.textPosition = .zero
                CTLineDraw(line, context)
                context.restoreGState()
            }
        }
        guard let drawn else { throw ScanError.render }
        self.box = box
        canvas = drawn
    }

    func apply(to page: Page) throws {
        do {
            var builder = try PageBuilder(PageContent(page: page))
            builder.removeTextLayer()
            try builder.overlay(box, canvas: canvas)
            try builder.build()
        } catch {
            throw ScanError.render
        }
    }

    private static func _spaced(_ line: [RecognizedWord]) -> [RecognizedWord] {
        zip(line, line.dropFirst()).flatMap { word, next in
            let (left, right) = word.box.minX <= next.box.minX ? (word.box, next.box) : (next.box, word.box)
            let gap = CGRect(x: left.maxX, y: word.box.minY, width: right.minX - left.maxX, height: word.box.height)
            return [word, RecognizedWord(text: " ", box: gap.standardized)]
        } + line.suffix(1)
    }
}

extension PageContent {
    var textLayer: [ContentGlyph] {
        glyphs.filter { $0.render == 3 }
    }
}

extension PageBuilder {
    mutating func removeTextLayer() {
        remove(content.textLayer)
    }
}
