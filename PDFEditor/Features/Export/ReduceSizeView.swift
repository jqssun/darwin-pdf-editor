#if os(macOS)
import SwiftUI

@MainActor
final class ReduceModel: ObservableObject {
    enum State: Equatable {
        case reducing
        case reduced(Data)
        case cannotReduceMore
    }

    let source: Data
    let password: String
    @Published var quality = ReduceQuality.saved {
        didSet { UserDefaults.standard.set(quality.dpi, forKey: ReduceQuality.key) }
    }

    @Published private(set) var states: [ReduceQuality: State] = [:]

    init(source: Data, password: String) {
        self.source = source
        self.password = password
    }

    var result: Data? {
        if case let .reduced(data) = states[quality] { data } else { nil }
    }

    func calculate() async {
        let quality = quality
        guard states[quality] == nil else { return }
        states[quality] = .reducing
        let source = source
        let password = password
        let reduced = await Task.detached { FileSizeReducer.reduce(source, password: password, to: quality) }.value
        states[quality] = reduced.map(State.reduced) ?? .cannotReduceMore
    }
}

struct ReduceSizeView: View {
    @StateObject var model: ReduceModel
    let close: (Data?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Document Quality")
                .font(.headline)
            Picker("Document Quality", selection: $model.quality) {
                ForEach(ReduceQuality.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.radioGroup)
            .labelsHidden()
            status
                .frame(height: 20)
            HStack {
                Spacer()
                Button("Cancel") { close(nil) }
                    .keyboardShortcut(.cancelAction)
                Button("Save As…") { close(model.result) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.result == nil)
            }
        }
        .padding(20)
        .frame(width: 340)
        .task(id: model.quality) { await model.calculate() }
    }

    @ViewBuilder private var status: some View {
        switch model.states[model.quality] {
        case let .reduced(data):
            Text("\(Self._size(model.source.count)) → \(Self._size(data.count))")
                .monospacedDigit()
        case .cannotReduceMore:
            Text("Cannot reduce the file size")
                .foregroundStyle(.secondary)
        case .reducing, nil:
            ProgressView()
                .controlSize(.small)
        }
    }

    private static func _size(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
}
#endif
