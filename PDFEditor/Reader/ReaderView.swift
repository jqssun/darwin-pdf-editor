import SwiftUI

struct ReaderView: View {
    @ObservedObject var document: PDFFileDocument
    let name: String
    @StateObject private var model = ReaderModel()
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        NavigationSplitView {
            SidebarView(model: model)
                .navigationSplitViewColumnWidth(min: 200, ideal: 240)
        } detail: {
            VStack(spacing: 0) {
                if let editor = model.editor {
                    ModeToolbar(editor: editor)
                        .environmentObject(model)
                }
                if model.file == nil {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if model.contactSheet, let editor = model.editor {
                    ContactSheet(model: model, editor: editor)
                } else {
                    DocumentScrollRepresentable(model: model)
                }
                status
            }
        }
        .inspector(isPresented: $model.showsInspector) {
            InspectorView(model: model)
                .inspectorColumnWidth(min: 260, ideal: 300)
        }
        .toolbar { toolbar }
        .task {
            model.open(document.data, name: name, document: document, undoManager: undoManager)
        }
        .focusedSceneObject(model)
        .focusedSceneObject(model.editor)
        .modifier(XFABinding(editor: model.editor))
        .alert(
            "Can't Open PDF",
            isPresented: Binding(
                get: { model.lastError != nil },
                set: { if !$0 { model.lastError = nil } }
            )
        ) {
            Button("OK") { model.lastError = nil }
        } message: {
            Text(model.lastError ?? "")
        }
    }

    private var status: some View {
        Text(model.statusLine)
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.bar)
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button {
                model.zoomOut()
            } label: {
                Image(systemName: "minus.magnifyingglass")
            }
            .help("Zoom Out")
            Text(model.zoomText)
                .monospacedDigit()
                .frame(width: 48)
            Button {
                model.zoomIn()
            } label: {
                Image(systemName: "plus.magnifyingglass")
            }
            .help("Zoom In")
        }
        ToolbarItem(placement: .principal) {
            if let editor = model.editor {
                ModePicker(editor: editor)
            }
        }
        ToolbarItem(placement: .primaryAction) {
            SearchField(model: model)
                .frame(width: 200)
        }
        ToolbarItem(placement: .primaryAction) {
            Button {
                model.showsInspector.toggle()
            } label: {
                Image(systemName: "sidebar.right")
            }
            .help("Inspector")
        }
    }
}
