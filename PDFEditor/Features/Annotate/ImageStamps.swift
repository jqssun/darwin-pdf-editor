import ImageIO
#if os(macOS)
import AppKit
#else
import UIKit
#endif

struct ImageStamp: Codable, Hashable, Identifiable {
    static let intent = "StampImage"
    static let minScale = 6.0
    private static let maxSide = 223.125

    let id: String
    var scale: Double

    static func scale(for size: CGSize) -> Double {
        guard size.width > 0, size.height > 0 else { return 40 }
        return size.height > size.width ? min(size.height, maxSide) : min(size.height * maxSide / size.width, size.height)
    }

    static func isImage(_ annot: Annot) -> Bool {
        annot.subtype == "Stamp" && !annot.isSignature && annot.intent == intent
    }

    @MainActor
    static func annotation(_ image: CGImage, height: Double? = nil, in doc: Doc, author: String) -> Annot? {
        let size = CGSize(width: image.width, height: image.height)
        let height = height ?? scale(for: size)
        let rect = CGRect(x: 0, y: 0, width: height * size.width / max(size.height, 1), height: height)
        let annot = AnnotationArt.stamp(ImageSignature(image: image), rect: rect, icon: nil, in: doc, author: author)
        annot?.intent = intent
        return annot
    }

    static func image(of annot: Annot) -> CGImage? {
        guard let form = annot.appearance, let place = Appearance.placement(of: form, in: annot.store, onto: annot.rect) else { return nil }
        let matrix = [place.a, place.b, place.c, place.d, place.tx, place.ty].map { PDFValue.format($0) }.joined(separator: " ")
        let body = "q \(matrix) cm /A Do Q"
        let page: [String: PDFValue] = [
            "MediaBox": .rect(annot.rect), "Contents": .stream([:], Data(body.utf8)), "Resources": .dict(["XObject": .dict(["A": form])])
        ]
        guard let content = try? PageContent(store: annot.store, page: page, num: nil), let first = content.images.first,
              let raw = ImageCodec.picture(first, in: content) else { return nil }
        let angle = Double(atan2(first.ctm.b, first.ctm.a)) * 180 / .pi
        return raw.turned(Int((angle / 90).rounded()) * 90 - annot.rotation)
    }
}

@MainActor
final class ImageStamps: ObservableObject {
    static let shared = ImageStamps(
        directory: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "PDFEditor", isDirectory: false)
            .appendingPathComponent("Stamps", isDirectory: false)
    )

    let directory: URL
    @Published private(set) var stamps: [ImageStamp] = []
    private var images: [String: CGImage] = [:]
    private var placed: [String: String] = [:]

    init(directory: URL) {
        self.directory = directory
        _sync()
    }

    func stamp(_ id: String) -> ImageStamp? {
        stamps.first { $0.id == id }
    }

    func image(_ id: String) -> CGImage? {
        if let cached = images[id] { return cached }
        let image = CGImageSourceCreateWithURL(_file(id) as CFURL, nil)
            .flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
        images[id] = image
        return image
    }

    @discardableResult
    func add(_ picture: PlatformImage) -> ImageStamp? {
        guard let image = picture.bitmap,
              let png = image.data(as: .png) else { return nil }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var number = UInt(max(0, Date.timeIntervalSinceReferenceDate)) + 1
        while FileManager.default.fileExists(atPath: _file("\(number).png").path) {
            number += 1
        }
        let stamp = ImageStamp(id: "\(number).png", scale: ImageStamp.scale(for: picture.size))
        guard FileManager.default.createFile(atPath: _file(stamp.id).path, contents: png) else { return nil }
        images[stamp.id] = image
        stamps.append(stamp)
        _save()
        return stamp
    }

    func remove(_ stamp: ImageStamp) {
        try? FileManager.default.removeItem(at: _file(stamp.id))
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

    func track(_ annot: Annot, id: String) {
        if let name = annot.name { placed[name] = id }
    }

    func remember(_ annot: Annot) {
        guard let id = annot.name.flatMap({ placed[$0] }) else { return }
        setScale(annot.rect.turned(annot.rotation).height, for: id)
    }

    private var _index: URL {
        _file("stamps.json")
    }

    private func _file(_ name: String) -> URL {
        directory.appendingPathComponent(name, isDirectory: false)
    }

    private func _sync() {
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

extension CGImage {
    func turned(_ degrees: Int, canvas: (Int, Int) -> CGContext? = ImageCodec.canvas(width:height:)) -> CGImage? {
        let turn = (degrees % 360 + 360) % 360
        guard turn != 0 else { return self }
        let w = turn % 180 == 0 ? width : height, h = turn % 180 == 0 ? height : width
        guard let context = canvas(w, h) else { return nil }
        context.interpolationQuality = .none
        context.translateBy(x: CGFloat(w) / 2, y: CGFloat(h) / 2)
        context.rotate(by: CGFloat(turn) * .pi / 180)
        context.draw(self, in: CGRect(x: -CGFloat(width) / 2, y: -CGFloat(height) / 2, width: CGFloat(width), height: CGFloat(height)))
        return context.makeImage()
    }
}
