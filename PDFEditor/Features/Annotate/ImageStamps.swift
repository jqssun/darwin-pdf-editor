import AppKit
import ImageIO
import PDFKit

struct ImageStamp: Codable, Hashable, Identifiable {
    static let icon = "/Image"
    static let minScale = 6.0
    private static let maxSide = 223.125

    let id: String
    var scale: Double

    static func scale(for size: CGSize) -> Double {
        guard size.width > 0, size.height > 0 else { return 40 }
        return size.height > size.width ? min(size.height, maxSide) : min(size.height * maxSide / size.width, size.height)
    }

    static func isImage(_ annotation: PDFAnnotation) -> Bool {
        guard annotation.type == "Stamp", annotation.value(forAnnotationKey: .signType) == nil else { return false }
        return (annotation as? StyledAnnotation)?.art is ImageSignature || annotation.value(forAnnotationKey: .iconName) as? String == icon
    }

    static func annotation(_ image: CGImage, uid: String = UUID().uuidString, in rect: CGRect, author: String) -> StyledAnnotation {
        let annotation = StyledAnnotation(.stamp, bounds: rect, author: author)
        annotation.art = ImageSignature(image: image, uid: uid)
        annotation.setValue(icon, forAnnotationKey: .iconName)
        return annotation
    }

    static func image(of annotation: PDFAnnotation) -> CGImage? {
        switch (annotation as? StyledAnnotation)?.art {
        case let picture as ImageSignature: picture.image
        case let snapshot as SnapshotArt: snapshot.image
        default: SnapshotArt(annotation)?.image
        }
    }
}

@MainActor
final class ImageStamps: ObservableObject {
    static let shared = ImageStamps(
        directory: URL.applicationSupportDirectory.appending(path: Bundle.main.bundleIdentifier ?? "PDFEditor").appending(path: "Stamps")
    )

    let directory: URL
    @Published private(set) var stamps: [ImageStamp] = []
    private var images: [String: CGImage] = [:]

    init(directory: URL) {
        self.directory = directory
        _sync()
    }

    func stamp(_ id: String) -> ImageStamp? {
        stamps.first { $0.id == id }
    }

    func image(_ id: String) -> CGImage? {
        if let cached = images[id] { return cached }
        let image = CGImageSourceCreateWithURL(directory.appending(path: id) as CFURL, nil)
            .flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
        images[id] = image
        return image
    }

    @discardableResult
    func add(_ picture: NSImage) -> ImageStamp? {
        guard let image = picture.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let png = image.data(as: .png) else { return nil }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var number = UInt(max(0, Date.timeIntervalSinceReferenceDate)) + 1
        while FileManager.default.fileExists(atPath: directory.appending(path: "\(number).png").path) {
            number += 1
        }
        let stamp = ImageStamp(id: "\(number).png", scale: ImageStamp.scale(for: picture.size))
        guard FileManager.default.createFile(atPath: directory.appending(path: stamp.id).path, contents: png) else { return nil }
        images[stamp.id] = image
        stamps.append(stamp)
        _save()
        return stamp
    }

    func remove(_ stamp: ImageStamp) {
        try? FileManager.default.removeItem(at: directory.appending(path: stamp.id))
        images[stamp.id] = nil
        stamps.removeAll { $0.id == stamp.id }
        _save()
    }

    func move(_ stamp: ImageStamp, to target: ImageStamp) {
        guard let from = stamps.firstIndex(where: { $0.id == stamp.id }), let to = stamps.firstIndex(where: { $0.id == target.id }),
              from != to else { return }
        stamps.insert(stamps.remove(at: from), at: to)
        _save()
    }

    func setScale(_ scale: Double, for id: String) {
        let scale = max(scale, ImageStamp.minScale)
        guard let index = stamps.firstIndex(where: { $0.id == id }), abs(stamps[index].scale - scale) > 0.001 else { return }
        stamps[index].scale = scale
        _save()
    }

    func remember(_ annotation: PDFAnnotation) {
        // next placement reuses resized height
        guard let id = ((annotation as? StyledAnnotation)?.art as? ImageSignature)?.uid else { return }
        setScale(annotation.bounds.turned(annotation.rotation).height, for: id)
    }

    private var _index: URL {
        directory.appending(path: "stamps.json")
    }

    private func _sync() {
        // drop entries without files, adopt loose pngs
        let listed = (try? Data(contentsOf: _index)).flatMap { try? JSONDecoder().decode([ImageStamp].self, from: $0) } ?? []
        let files = Set((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [])
        var synced = listed.filter { files.contains($0.id) }
        for file in files.sorted() where file.lowercased().hasSuffix(".png") && !synced.contains(where: { $0.id == file }) {
            guard let image = image(file) else { continue }
            synced.append(ImageStamp(id: file, scale: ImageStamp.scale(for: CGSize(width: image.width, height: image.height))))
        }
        stamps = synced
        if synced != listed { _save() }
    }

    private func _save() {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? JSONEncoder().encode(stamps).write(to: _index, options: .atomic)
    }
}

struct SnapshotArt: Art {
    let data: Data
    let page: CGPDFPage
    let turn: Int

    init?(_ annotation: PDFAnnotation) {
        let bounds = annotation.bounds
        let out = NSMutableData()
        var box = CGRect(origin: .zero, size: bounds.size)
        guard bounds.width > 0, bounds.height > 0, let consumer = CGDataConsumer(data: out),
              let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { return nil }
        context.beginPDFPage(nil)
        context.translateBy(x: -bounds.minX, y: -bounds.minY)
        annotation.draw(with: .mediaBox, in: context)
        context.endPDFPage()
        context.closePDF()
        guard let provider = CGDataProvider(data: out), let page = CGPDFDocument(provider)?.page(at: 1) else { return nil }
        data = out as Data
        self.page = page
        turn = annotation.rotation
    }

    var image: CGImage? {
        guard let content = try? PageContent(data: data), let first = content.images.first,
              let raw = ImageCodec.render(first.ref, reader: content.reader, mask: first.isMask)?.makeImage() else { return nil }
        let angle = Double(atan2(first.ctm.b, first.ctm.a)) * 180 / .pi
        return raw.turned(Int((angle / 90).rounded()) * 90 - turn)
    }

    func draw(in rect: CGRect, context: CGContext) {
        // snapshot already shows its turn, so undo it to stay upright
        let look = rect.turned(turn)
        let box = page.getBoxRect(.mediaBox)
        context.saveGState()
        context.translateBy(x: rect.midX, y: rect.midY)
        context.rotate(by: -CGFloat(turn) * .pi / 180)
        context.translateBy(x: -rect.midX, y: -rect.midY)
        context.translateBy(x: look.minX, y: look.minY)
        context.scaleBy(x: look.width / box.width, y: look.height / box.height)
        context.drawPDFPage(page)
        context.restoreGState()
    }
}

extension CGImage {
    func turned(_ degrees: Int) -> CGImage? {
        let turn = (degrees % 360 + 360) % 360
        guard turn != 0 else { return self }
        let w = turn % 180 == 0 ? width : height, h = turn % 180 == 0 ? height : width
        guard let context = ImageCodec.canvas(width: w, height: h) else { return nil }
        context.interpolationQuality = .none
        context.translateBy(x: CGFloat(w) / 2, y: CGFloat(h) / 2)
        context.rotate(by: CGFloat(turn) * .pi / 180)
        context.draw(self, in: CGRect(x: -CGFloat(width) / 2, y: -CGFloat(height) / 2, width: CGFloat(width), height: CGFloat(height)))
        return context.makeImage()
    }
}
