import SwiftUI

struct CommitField: View {
    private let title: LocalizedStringKey
    private let key: String
    private let stored: () -> String
    private let prompt: Text
    private let editor: DocumentEditor
    private let commit: (String) -> Bool
    @State private var draft: String
    @FocusState private var focused: Bool

    init(
        _ title: LocalizedStringKey,
        key: String,
        value: @autoclosure @escaping () -> String,
        prompt: Text = Text("-"),
        editor: DocumentEditor,
        commit: @escaping (String) -> Bool
    ) {
        self.title = title
        self.key = key
        stored = value
        self.prompt = prompt
        self.editor = editor
        self.commit = commit
        _draft = State(initialValue: value())
    }

    var body: some View {
        FormTextField(title, text: $draft, prompt: prompt, axis: Self._axis)
            .multilineTextAlignment(.trailing)
            .focused($focused)
            .onSubmit(_commit)
            .onChange(of: focused) { if $0 { editor.pending[key] = _commit } else { _end() } }
            .task(id: stored()) { draft = stored() }
            .onDisappear(perform: _end)
    }

    #if os(macOS)
    private static let _axis = Axis.vertical
    #else
    private static let _axis = Axis.horizontal
    #endif

    private func _end() {
        editor.pending[key] = nil
        _commit()
    }

    private func _commit() {
        guard draft != stored(), !commit(draft) else { return }
        draft = stored()
    }
}
