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
        let sources = pages.map { $0.standalone() }
        Task {
            if let results = await job._run(sources, work: work) {
                job.finishing = true
                await Task.yield()
                apply(zip(pages, results).map { (page: $0, result: $1) })
            }
            show(nil)
        }
    }

    func cancel() {
        cancelled = true
        queue.cancelAllOperations()
        _resume(nil)
    }

    private func _run(_ sources: [Data], work: @escaping Work) async -> [Result<Outcome, Error>]? {
        await withCheckedContinuation { waiter in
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
        HStack {
            Picker("Pages Range", selection: $range) {
                Text("All pages").tag(PageRange.all)
                Text("Pages from").tag(PageRange.custom)
                Text("Current page").tag(PageRange.current)
            }
            #if os(macOS)
            .pickerStyle(.radioGroup)
            #else
            .pickerStyle(.menu)
            #endif
            .labelsHidden()
            HStack {
                StepperField(value: $from, range: 1 ... max(count, 1), format: .number)
                Text("to")
                StepperField(value: $to, range: 1 ... max(count, 1), format: .number)
            }
            .disabled(range != .custom)
        }
    }
}

struct StepperField<Format: ParseableFormatStyle>: View where Format.FormatInput: Strideable, Format.FormatOutput == String {
    @Binding var value: Format.FormatInput
    let range: ClosedRange<Format.FormatInput>
    let format: Format

    var body: some View {
        Stepper(value: $value, in: range) {
            TextField("", value: $value, format: format)
                .frame(width: 48)
        }
    }
}

struct PageRangeSheet<Extra: View>: View {
    let title: String
    let count: Int
    let current: Int
    @ViewBuilder let extra: () -> Extra
    let apply: ([Int]) -> Void
    @Environment(\.dismiss) private var dismiss
    @AppStorage(PageRange.key) private var range = PageRange.all
    @State private var from = 1
    @State private var to = 1

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title)
                .font(.headline)
            PageRangePicker(range: $range, from: $from, to: $to, count: count)
            extra()
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Apply") {
                    apply(_pages)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(_pages.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 340)
        .onAppear {
            from = current + 1
            to = count
        }
    }

    private var _pages: [Int] {
        range.pages(count: count, current: current, from: from, to: to)
    }
}
