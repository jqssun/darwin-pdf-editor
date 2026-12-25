import CoreGraphics
import SwiftUI

@MainActor
final class PageJob<Outcome: Sendable>: ObservableObject {
    typealias Work = @Sendable (Int, Data, CGPDFPage) throws -> Outcome
    typealias Results = [(page: Page, result: Result<Outcome, Error>)]

    let total: Int
    @Published private(set) var done = 0
    @Published private(set) var finishing = false
    @Published private(set) var cancelled = false
    private let queue = OperationQueue()
    private var results: [Result<Outcome, Error>?]
    private var waiter: CheckedContinuation<[Result<Outcome, Error>]?, Never>?

    private init(total: Int, lanes: Int) {
        self.total = total
        results = Array(repeating: nil, count: total)
        queue.maxConcurrentOperationCount = lanes
    }

    static func start(
        _ pages: [Page],
        lanes: Int,
        work: @escaping Work,
        show: @escaping (PageJob?) -> Void,
        apply: @escaping (Results) -> Void
    ) {
        let job = PageJob(total: pages.count, lanes: lanes)
        show(job)
        Task {
            if let results = await job._run(pages, work: work) {
                job.finishing = true
                await Task.yield()
                apply(results)
            }
            show(nil)
        }
    }

    static func run(_ pages: [Page], lanes: Int, work: @escaping Work) async -> Results {
        await PageJob(total: pages.count, lanes: lanes)._run(pages, work: work) ?? []
    }

    func cancel() {
        cancelled = true
        queue.cancelAllOperations()
        _resume(nil)
    }

    private func _run(_ pages: [Page], work: @escaping Work) async -> Results? {
        guard !cancelled else { return nil }
        guard !pages.isEmpty else { return [] }
        let sources = pages.map { $0.standalone() }
        let outcomes = await withCheckedContinuation { waiter in
            self.waiter = waiter
            for (position, source) in sources.enumerated() {
                queue.addOperation { [weak self] in
                    let result = Result {
                        guard let page = PageRaster.open(source) else { throw ScanError.content }
                        return try work(position, source, page)
                    }
                    Task { @MainActor in self?._record(result, at: position) }
                }
            }
        }
        return outcomes.map { zip(pages, $0).map { (page: $0, result: $1) } }
    }

    private func _record(_ result: Result<Outcome, Error>, at position: Int) {
        guard waiter != nil else { return }
        results[position] = result
        done += 1
        if done == total { _resume(results.compactMap(\.self)) }
    }

    private func _resume(_ value: [Result<Outcome, Error>]?) {
        waiter?.resume(returning: value)
        waiter = nil
    }
}

struct JobProgress<Outcome: Sendable>: View {
    @ObservedObject var job: PageJob<Outcome>

    var body: some View {
        HStack(spacing: 8) {
            ProgressView(value: Double(job.done), total: Double(max(job.total, 1)))
                .frame(width: 100)
            Text(_status)
                .font(.caption)
                .monospacedDigit()
            Button("Cancel") { job.cancel() }
                .disabled(job.cancelled || job.finishing)
        }
    }

    private var _status: LocalizedStringKey {
        if job.cancelled { return "Cancelling…" }
        if job.finishing { return "Finishing…" }
        return "Processing page \(min(job.done + 1, job.total)) of \(job.total)"
    }
}

enum PageRange: String {
    case all
    case current
    case custom

    static let key = "PDFEditor.scan.pages"

    func pages(count: Int, current: Int, from: Int, to: Int) -> [Int] {
        switch self {
        case .all: Array(0 ..< count)
        case .current: count > 0 ? [min(max(current, 0), count - 1)] : []
        case .custom: from <= to ? Array(max(from, 1) - 1 ..< min(to, count)) : []
        }
    }
}

struct PageRangePicker: View {
    @Binding var range: PageRange
    @Binding var from: Int
    @Binding var to: Int
    let count: Int

    var body: some View {
        #if os(macOS)
        Picker("Pages Range", selection: $range) { _options }
            .pickerStyle(.radioGroup)
            .labelsHidden()
        if range == .custom {
            HStack {
                _field("From", $from)
                Text("to")
                _field("To", $to)
            }
            .labelsHidden()
        }
        #else
        MenuPicker("Pages Range", selection: $range) { _options }
        if range == .custom {
            _field("From", $from)
            _field("To", $to)
        }
        #endif
    }

    @ViewBuilder private var _options: some View {
        Text("All pages").tag(PageRange.all)
        Text("Pages from").tag(PageRange.custom)
        Text("Current page").tag(PageRange.current)
    }

    private func _field(_ title: LocalizedStringKey, _ value: Binding<Int>) -> some View {
        NumberField(title, value: value, in: 1 ... max(count, 1))
    }
}

struct PageSpan: DynamicProperty {
    @AppStorage(PageRange.key) private var range = PageRange.all
    @State private var from: Int?
    @State private var to: Int?

    func pages(count: Int, current: Int) -> [Int] {
        range.pages(count: count, current: current, from: from ?? current + 1, to: to ?? count)
    }

    func picker(count: Int, current: Int) -> PageRangePicker {
        PageRangePicker(range: $range, from: Self._bound($from, current + 1), to: Self._bound($to, count), count: count)
    }

    private static func _bound(_ value: Binding<Int?>, _ fallback: Int) -> Binding<Int> {
        Binding { value.wrappedValue ?? fallback } set: { value.wrappedValue = $0 }
    }
}
