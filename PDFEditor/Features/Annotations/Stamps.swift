import CoreText
#if os(macOS)
import AppKit
#else
import UIKit
#endif

struct StampStyle: Codable, Hashable {
    enum Shape: String, Codable {
        case box, tag, pill
    }

    static let customName = "Custom"

    var name: String
    var text: String
    var shape: Shape
    var scale: Double
    var textColor: RGBA?
    var border: RGBA?
    var start: RGBA?
    var end: RGBA?
    var date: Bool
    var time: Bool

    init(
        name: String,
        text: String,
        shape: Shape,
        scale: Double,
        textColor: RGBA?,
        border: RGBA?,
        start: RGBA? = nil,
        end: RGBA? = nil,
        date: Bool = false,
        time: Bool = false
    ) {
        self.name = name
        self.text = text
        self.shape = shape
        self.scale = scale
        self.textColor = textColor
        self.border = border
        self.start = start
        self.end = end
        self.date = date
        self.time = time
    }

    init?(_ annot: Annot) {
        guard let json = annot.custom(PrivateKey.stamp)?.text,
              let style = try? JSONDecoder().decode(Self.self, from: Data(json.utf8)) else { return nil }
        self = style
    }

    static func custom(_ text: String, preset: StampStyle, date: Bool, time: Bool) -> StampStyle {
        var style = preset
        style.name = customName
        style.text = text
        style.date = date
        style.time = time
        style.scale = date || time ? 55 : 40
        return style
    }

    func write(to annot: Annot) {
        annot.icon = name
        guard let json = try? JSONEncoder().encode(self) else { return }
        annot.setCustom(PrivateKey.stamp, .text(String(decoding: json, as: UTF8.self)))
    }

    func lines(at moment: Date) -> [String] {
        guard date || time else { return [text] }
        let formatter = DateFormatter()
        formatter.dateStyle = date ? .short : .none
        formatter.timeStyle = time ? .short : .none
        return [text, formatter.string(from: moment)]
    }

    func size(at moment: Date) -> CGSize {
        let height = scale
        let width = zip(lines(at: moment), _fonts(height: height)).map { text, font in
            CTLineGetTypographicBounds(FreeTextLayout.line(text, font: font, color: .black), nil, nil, nil)
        }.max() ?? 0
        let pad = height * 0.6
        return CGSize(width: max(ceil(width + pad + (shape == .tag ? height * 0.35 : 0)), height), height: height)
    }

    func draw(in rect: CGRect, context: CGContext, date moment: Date) {
        let stroke = max(1, rect.height * 0.05)
        let path = _path(rect.insetBy(dx: stroke / 2, dy: stroke / 2))
        context.saveGState()
        if let start, let end, start.visible || end.visible,
           let gradient = CGGradient(
               colorsSpace: CGColorSpaceCreateDeviceRGB(),
               colors: [start.platform.cgColor, end.platform.cgColor] as CFArray,
               locations: [0, 1]
           )
        {
            context.addPath(path)
            context.clip()
            context.drawLinearGradient(
                gradient,
                start: CGPoint(x: rect.midX, y: rect.maxY),
                end: CGPoint(x: rect.midX, y: rect.minY),
                options: []
            )
        }
        context.restoreGState()
        if let border, border.visible {
            context.setStrokeColor(border.platform.cgColor)
            context.setLineWidth(stroke)
            context.addPath(path)
            context.strokePath()
        }
        let lines = zip(lines(at: moment), _fonts(height: rect.height)).map { FreeTextLayout.line(
            $0,
            font: $1,
            color: (textColor ?? .white).platform
        ) }
        let metrics = lines.map { line in
            var ascent: CGFloat = 0, descent: CGFloat = 0
            let width = CTLineGetTypographicBounds(line, &ascent, &descent, nil)
            return (width: CGFloat(width), ascent: ascent, descent: descent)
        }
        let center = rect.midX - (shape == .tag ? rect.height * 0.175 : 0)
        var y = rect.midY + metrics.reduce(0) { $0 + $1.ascent + $1.descent } / 2
        context.saveGState()
        context.textMatrix = .identity
        for (line, metric) in zip(lines, metrics) {
            y -= metric.ascent
            context.textPosition = CGPoint(x: center - metric.width / 2, y: y)
            CTLineDraw(line, context)
            y -= metric.descent
        }
        context.restoreGState()
    }

    func image(height: CGFloat) -> PlatformImage {
        let size = size(at: Date())
        let scale = height / size.height
        return .drawn(CGSize(width: size.width * scale, height: height)) { context, _ in
            context.scaleBy(x: scale, y: scale)
            draw(in: CGRect(origin: .zero, size: size), context: context, date: Date())
        }
    }

    private func _fonts(height: CGFloat) -> [PlatformFont] {
        let sizes: [CGFloat] = date || time ? [0.36, 0.2] : [0.5]
        return sizes.map { PlatformFont(name: "Helvetica-Bold", size: height * $0) ?? .boldSystemFont(ofSize: height * $0) }
    }

    private func _path(_ rect: CGRect) -> CGPath {
        switch shape {
        case .tag:
            let notch = rect.height * 0.35
            let path = CGMutablePath()
            path.addLines(between: [
                CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX - notch, y: rect.minY), CGPoint(x: rect.maxX, y: rect.midY),
                CGPoint(x: rect.maxX - notch, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY)
            ])
            path.closeSubpath()
            return path
        case .pill:
            return CGPath(roundedRect: rect, cornerWidth: rect.height / 2, cornerHeight: rect.height / 2, transform: nil)
        case .box:
            let radius = rect.height * 0.15
            return CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        }
    }
}

extension StampStyle {
    private static let green = (text: RGBA(63, 107, 28), start: RGBA(242, 247, 234, 216), end: RGBA(206, 224, 198, 216))
    private static let red = (text: RGBA(145, 15, 5), start: RGBA(249, 234, 232, 216), end: RGBA(255, 198, 198, 216))
    private static let blue = (text: RGBA(22, 38, 99), start: RGBA(232, 242, 255, 216), end: RGBA(201, 206, 226, 216))

    private static func _box(_ name: String, _ text: String, _ palette: (text: RGBA, start: RGBA, end: RGBA)) -> StampStyle {
        StampStyle(
            name: name,
            text: text,
            shape: .box,
            scale: 40,
            textColor: palette.text,
            border: palette.text,
            start: palette.start,
            end: palette.end
        )
    }

    static let standard: [StampStyle] = [
        _box("SBApproved", "APPROVED", green),
        _box("SBNotApproved", "NOT APPROVED", red),
        _box("SBDraft", "DRAFT", blue),
        _box("SBFinal", "FINAL", green),
        _box("SBVoid", "VOID", red),
        _box("SBForComment", "FOR COMMENT", blue),
        _box("SBCompleted", "COMPLETED", green),
        _box("SBConfidential", "CONFIDENTIAL", blue),
        _box("SBForPublicRelease", "FOR PUBLIC RELEASE", blue),
        _box("SBNotForPublicRelease", "NOT FOR PUBLIC RELEASE", blue),
        _box("SBPreliminaryResults", "PRELIMINARY RESULTS", blue),
        _box("SBInformationOnly", "INFORMATION ONLY", blue),
        StampStyle(
            name: "SHAccepted",
            text: "ACCEPTED",
            shape: .pill,
            scale: 30,
            textColor: nil,
            border: RGBA(35, 94, 22),
            start: RGBA(170, 216, 119),
            end: RGBA(63, 104, 28)
        ),
        StampStyle(
            name: "SBRejected",
            text: "REJECTED",
            shape: .pill,
            scale: 30,
            textColor: nil,
            border: RGBA(158, 0, 0),
            start: RGBA(255, 124, 102),
            end: RGBA(206, 22, 7)
        ),
        StampStyle(
            name: "SHWitness",
            text: "WITNESS",
            shape: .tag,
            scale: 30,
            textColor: .black,
            border: RGBA(214, 175, 66),
            start: RGBA(249, 242, 165),
            end: RGBA(252, 239, 112)
        ),
        StampStyle(
            name: "SHInitialsHere",
            text: "INITIAL HERE",
            shape: .tag,
            scale: 30,
            textColor: .black,
            border: RGBA(66, 56, 130),
            start: RGBA(204, 196, 255),
            end: RGBA(137, 124, 204)
        ),
        StampStyle(
            name: "SHSignHere",
            text: "SIGN HERE",
            shape: .tag,
            scale: 30,
            textColor: .black,
            border: RGBA(127, 0, 0),
            start: RGBA(255, 140, 114),
            end: RGBA(237, 68, 40)
        ),
        StampStyle(
            name: "#DRevised",
            text: "REVISED",
            shape: .box,
            scale: 55,
            textColor: blue.text,
            border: blue.text,
            start: blue.start,
            end: blue.end,
            date: true,
            time: true
        )
    ]

    static let presets: [StampStyle] = [
        StampStyle(name: customName, text: "", shape: .box, scale: 40, textColor: .black, border: .clear, start: .clear, end: .clear),
        StampStyle(
            name: customName,
            text: "",
            shape: .box,
            scale: 40,
            textColor: RGBA(64, 107, 28),
            border: RGBA(64, 107, 28),
            start: RGBA(242, 247, 234, 216),
            end: RGBA(206, 224, 198, 216)
        ),
        StampStyle(
            name: customName,
            text: "",
            shape: .box,
            scale: 40,
            textColor: RGBA(145, 15, 5),
            border: RGBA(145, 15, 5),
            start: RGBA(250, 234, 232, 216),
            end: RGBA(255, 199, 199, 216)
        ),
        StampStyle(
            name: customName,
            text: "",
            shape: .box,
            scale: 40,
            textColor: RGBA(23, 38, 99),
            border: RGBA(23, 38, 99),
            start: RGBA(232, 242, 255, 216),
            end: RGBA(200, 206, 226, 216)
        )
    ]
}

enum StampChoice: Codable, Hashable {
    case text(StampStyle)
    case image(String)

    static let initial = StampChoice.text(StampStyle.standard[0])
}

enum StampPick: Codable, Hashable {
    case stamp(StampChoice)
    case mark(Mark)
    case signature(String)

    static let initial = StampPick.stamp(.initial)

    @MainActor
    init?(_ tool: PageTool) {
        switch tool {
        case let tool as StampTool: self = .stamp(tool.stamp)
        case let tool as MarkTool: self = .mark(tool.mark)
        case let tool as SignatureTool: self = .signature(tool.signature.uid)
        default: return nil
        }
    }

    @MainActor
    func tool(_ settings: AnnotationsSettings, images: ImageStamps = .shared, store: SignatureStore = .shared) -> AnnotatingTool? {
        switch self {
        case .stamp(.image(let id)) where images.stamp(id) == nil: nil
        case let .stamp(stamp): StampTool(stamp, settings: settings, images: images)
        case let .mark(mark): MarkTool(mark)
        case let .signature(uid): store.mine.first { $0.uid == uid }.map(SignatureTool.init)
        }
    }
}

@MainActor
final class StampTool: AnnotatingTool {
    static let overlapStep: CGFloat = 10

    let stamp: StampChoice
    private let settings: AnnotationsSettings
    private let images: ImageStamps

    init(_ stamp: StampChoice, settings: AnnotationsSettings, images: ImageStamps = .shared) {
        self.stamp = stamp
        self.settings = settings
        self.images = images
    }

    var button: AnnotationsTool {
        .stamp
    }

    var params: ToolKind? {
        nil
    }

    var cursor: Cursor {
        .crosshair
    }

    func begin(_ hit: PageHit, editor: DocumentEditor) {}

    func drag(_ hit: PageHit, editor: DocumentEditor) {}

    func end(_ hit: PageHit, editor: DocumentEditor) {
        switch stamp {
        case let .text(style):
            Self.place(style, at: hit.point, on: hit.page, editor: editor, author: settings.author)
        case let .image(id):
            guard let stamp = images.stamp(id), let image = images.image(id),
                  let annot = ImageStamp.annotation(image, height: stamp.scale, in: editor.doc, author: settings.author) else { return }
            images.track(annot, id: id)
            Self.place(annot, at: hit.point, on: hit.page, editor: editor)
        }
    }

    static func place(_ stamp: StampStyle, at point: CGPoint, on page: Page, editor: DocumentEditor, author: String) {
        place(make(stamp, in: editor.doc, author: author), at: point, on: page, editor: editor)
    }

    static func make(_ stamp: StampStyle, in doc: Doc, author: String) -> Annot {
        let annot = Annot.make("Stamp", rect: CGRect(origin: .zero, size: stamp.size(at: Date())), in: doc, author: author)
        stamp.write(to: annot)
        return annot
    }

    static func place(_ annot: Annot, at point: CGPoint, on page: Page, editor: DocumentEditor) {
        center(annot, at: point, on: page)
        AnnotationArt.refresh(annot)
        editor.add([annot], to: page, name: String(localized: "Stamp"))
    }

    static func center(_ annot: Annot, at point: CGPoint, on page: Page) {
        let size = annot.rect.size
        var rect = CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height)
        while page.annots.contains(where: { $0.subtype == "Stamp" && $0.rect.equalTo(rect) }) {
            rect = rect.offsetBy(dx: overlapStep, dy: -overlapStep)
        }
        annot.rect = rect.clamped(in: page.cropBox)
    }
}

@MainActor
final class SignatureTool: PressTool {
    static var hints: [String] {
        [fields]
    }

    let signature: any Signature

    init(_ signature: any Signature) {
        self.signature = signature
    }

    func begin(_ hit: PageHit, editor: DocumentEditor) {
        SignaturePlacement.place(signature, at: hit.point, page: hit.index, editor: editor)
    }
}
