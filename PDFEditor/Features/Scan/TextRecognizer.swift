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
        let locale = Locale(identifier: language)
        let name = locale.language.script == nil
            ? Locale.current.localizedString(forLanguageCode: _code(language))
            : Locale.current.localizedString(forIdentifier: language)
        return (name ?? language).capitalized(with: .current)
    }

    static func recognize(
        _ image: CGImage,
        languages: [String],
        level: OCRLevel,
        progress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws -> [RecognizedWord] {
        let request = VNRecognizeTextRequest()
        request.revision = VNRecognizeTextRequest.currentRevision
        request.recognitionLevel = level.vision
        request.recognitionLanguages = languages
        request.usesLanguageCorrection = true
        request.progressHandler = { _, fraction, _ in progress(fraction) }
        let box = _Request(request)
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            try VNImageRequestHandler(cgImage: image).perform([box.request])
            try Task.checkCancellation()
        } onCancel: {
            box.request.cancel()
        }
        return (request.results ?? []).flatMap(_words)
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
        Locale(identifier: language).language.languageCode?.identifier ?? language
    }

    private final class _Request: @unchecked Sendable {
        let request: VNRecognizeTextRequest

        init(_ request: VNRecognizeTextRequest) {
            self.request = request
        }
    }
}

enum TextLayer {
    static func apply(_ words: [RecognizedWord], to page: Page) throws {
        let size = page.displaySize, back = page.transform.inverted()
        let font = CTFontCreateWithName("Helvetica" as CFString, 1, nil)
        let ascent = CTFontGetAscent(font), descent = CTFontGetDescent(font)
        do {
            try page.overlay { context in
                context.concatenate(back)
                context.setTextDrawingMode(.invisible)
                for word in words {
                    let box = CGRect(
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
                    guard width > 0, box.width > 0, box.height > 0 else { continue }
                    let scaleY = box.height / (ascent + descent)
                    context.saveGState()
                    context.translateBy(x: box.minX, y: box.minY + descent * scaleY)
                    context.scaleBy(x: box.width / width, y: scaleY)
                    context.textMatrix = .identity
                    context.textPosition = .zero
                    CTLineDraw(line, context)
                    context.restoreGState()
                }
            }
        } catch {
            throw ScanError.render
        }
    }
}
