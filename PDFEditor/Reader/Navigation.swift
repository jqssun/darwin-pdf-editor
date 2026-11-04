import Foundation

enum ScreenMove {
    case scroll(CGFloat)
    case page(Int, end: Bool)
}

extension ReaderModel {
    private static let _decimal = {
        let format = NumberFormatter()
        format.numberStyle = .decimal
        return format
    }()

    func page(stepping step: Int) -> Int? {
        let page = currentPage
        let target: Int? = if display != .twoPages || pageCount < 3 {
            page + step
        } else if step > 0 {
            page + 2 < pageCount ? page + 2 : page % 2 == 0 ? page + 1 : nil
        } else {
            page >= 2 ? page - 2 : page == 1 ? 0 : nil
        }
        return target.flatMap { (0 ..< pageCount).contains($0) ? $0 : nil }
    }

    var pageName: String {
        editor?.doc.label(at: currentPage) ?? String(currentPage + 1)
    }

    func page(named text: String) -> Int? {
        if let index = editor?.doc.index(ofLabel: text) { return index }
        let number = Self._decimal.number(from: text)?.intValue ?? 0
        return number > 0 && number <= pageCount ? number - 1 : nil
    }

    func canMoveScreen(_ step: Int, in clip: CGRect) -> Bool {
        _room(step, in: clip) > 1.99 || page(stepping: step) != nil
    }

    func screenMove(_ step: Int, in clip: CGRect) -> ScreenMove? {
        guard _room(step, in: clip) > 1.99 else { return page(stepping: step).map { .page($0, end: step < 0) } }
        guard let frame = frames[page: currentPage] else { return nil }
        let fits = abs(frame.rect.height - clip.height) <= 32
        if fits, abs(frame.origin(end: false, in: clip.size).y - clip.minY) < 32 {
            return page(turning: step).map { .page($0, end: false) }
        }
        return .scroll(CGFloat(step) * (fits ? frame.rect.height : clip.height - 50))
    }

    private func _room(_ step: Int, in clip: CGRect) -> CGFloat {
        step > 0 ? contentSize.height - clip.maxY : clip.minY
    }
}
