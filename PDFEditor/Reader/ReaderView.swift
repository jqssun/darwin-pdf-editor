import SwiftUI

struct ReaderView: View {
    @ObservedObject var document: PDFFileDocument
    let name: String
    @StateObject private var model = ReaderModel()
    @AppStorage("PDFEditor.reader.showsSidebar") private var showsSidebar = true
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        NavigationSplitView(columnVisibility: _columns) {
            SidebarView(model: model)
                .navigationSplitViewColumnWidth(min: 200, ideal: 240)
        } detail: {
            VStack(spacing: 0) {
                if let editor = model.editor {
                    ModeToolbar(editor: editor)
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
            .toolbar { toolbar }
            .environmentObject(model)
        }
        .inspector(isPresented: $model.showsInspector) {
            InspectorView(model: model)
                .inspectorColumnWidth(min: 260, ideal: 300)
        }
        .searchable(text: $model.query, placement: .toolbar, prompt: Text("Search"))
        .background(SearchMenu(model: model))
        .task {
            model.open(document.data, name: name, document: document, undoManager: undoManager)
        }
        .focusedSceneObject(model)
        .focusedSceneObject(model.editor)
        .modifier(XFABinding(editor: model.editor))
        .onDisappear { model.close() }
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

    private var _columns: Binding<NavigationSplitViewVisibility> {
        Binding { showsSidebar ? .all : .detailOnly } set: { showsSidebar = $0 != .detailOnly }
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
        ToolbarItem(placement: .principal) {
            if let editor = model.editor {
                ModePicker(editor: editor)
            }
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                model.zoomOut()
            } label: {
                Label("Zoom Out", systemImage: "minus.magnifyingglass")
            }
            .help("Zoom Out")
            TextField("Zoom", value: _zoom, format: .percent.precision(.fractionLength(0)))
                .multilineTextAlignment(.center)
                .monospacedDigit()
                .frame(width: 52)
            Button {
                model.zoomIn()
            } label: {
                Label("Zoom In", systemImage: "plus.magnifyingglass")
            }
            .help("Zoom In")
        }
        if #available(macOS 26, *) {
            ToolbarSpacer(.fixed, placement: .primaryAction)
        }
        ToolbarItem(placement: .primaryAction) {
            Button {
                model.showsInspector.toggle()
            } label: {
                Label("Inspector", systemImage: "sidebar.right")
            }
            .help("Inspector")
        }
    }

    private var _zoom: Binding<Double> {
        Binding { Double(model.zoom) } set: { model.setZoom(CGFloat($0)) }
    }
}
