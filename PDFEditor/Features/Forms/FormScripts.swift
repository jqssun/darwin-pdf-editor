import AppKit
@preconcurrency import JavaScriptCore
import OSLog

@MainActor
final class FormScripts {
    struct Alert: Equatable {
        let message: String
        let title: String
        let icon: Int
        let type: Int
    }

    struct Event {
        var name: String
        var type = "Field"
        var target: String?
        var source: String?
        var value = ""
        var change = ""
        var willCommit = false
        var selStart = 0
        var selEnd = 0
        var rc = true
    }

    private static let limit: Double = 1
    private static let alertLimit = 5
    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "PDFEditor", category: "FormScripts")

    var present: @MainActor (Alert) -> Int = FormScripts._present
    var println: @MainActor (String) -> Void = { FormScripts.logger.info("\($0, privacy: .public)") }
    var calculate = true
    let doc: Doc
    let context: JSContext
    var actions: FormActions
    private var bridge: JSValue?
    private(set) weak var editor: DocumentEditor?
    private var index: (fields: [String: Field], names: [String])?
    private var running = false
    private var pending = false
    private var calculating = false
    private var source: String?
    private var current: String?
    private var alerts = 0

    init?(doc: Doc) {
        let actions = FormActions(doc: doc)
        guard !actions.isEmpty, let context = JSContext() else { return nil }
        self.doc = doc
        self.actions = actions
        self.context = context
        Self._limit(context)
        context.exceptionHandler = { [weak self] _, error in
            let message = error?.toString() ?? ""
            MainActor.assumeIsolated { self?.println(message) }
        }
        _install()
        _entry(nil) {
            for script in actions.document {
                var event = Event(name: "Open", type: "Doc")
                _run(script, &event)
            }
        }
    }

    var names: [String] {
        _index().names
    }

    func field(_ name: String) -> Field? {
        _index().fields[name]
    }

    func group(_ name: String) -> [Field] {
        if let field = field(name) { return [field] }
        let prefix = name + "."
        return names.filter { $0.hasPrefix(prefix) }.compactMap(field)
    }

    func keystrokes(_ field: Field) -> InlineEditor.Filter? {
        guard let script = actions.script("K", field: field) else { return nil }
        return { [weak self] text, range, change in
            guard let self else { return Self._replace(text, range, change) }
            var event = Event(
                name: "Keystroke",
                target: field.name,
                value: text,
                change: change,
                selStart: range.location,
                selEnd: range.upperBound
            )
            _entry(editor) { _run(script, &event) }
            guard event.rc else { return nil }
            let length = (text as NSString).length
            let start = min(max(event.selStart, 0), length)
            return Self._replace(text, NSRange(location: start, length: min(max(event.selEnd, start), length) - start), event.change)
        }
    }

    func commit(_ field: Field, value: String, editor: DocumentEditor) {
        _entry(editor) {
            source = field.name
            if value != field.string { assign(field, value) }
        }
    }

    func check(_ field: Field, states: [Bool], editor: DocumentEditor) {
        _entry(editor) {
            source = field.name
            guard states != field.states else { return }
            if let script = actions.script("V", field: field) {
                let value = zip(field.widgets, states).first { $0.1 }?.0.onState ?? Field.off
                var event = Event(name: "Validate", target: field.name, value: value)
                _run(script, &event)
                guard event.rc else { return }
            }
            store(field, states: states)
        }
    }

    func recalculate(editor: DocumentEditor) {
        _entry(editor) { pending = true }
    }

    func focus(_ widget: Annot, editor: DocumentEditor) {
        _widget("Fo", "Focus", widget, editor)
    }

    func blur(_ widget: Annot, editor: DocumentEditor) {
        _widget("Bl", "Blur", widget, editor)
    }

    func mouseDown(_ widget: Annot, editor: DocumentEditor) {
        _widget("D", "Mouse Down", widget, editor)
    }

    func mouseUp(_ widget: Annot, editor: DocumentEditor) {
        _widget(actions.script("A", widget: widget) == nil ? "U" : "A", "Mouse Up", widget, editor)
    }

    func display(_ field: Field) -> String? {
        guard let script = actions.script("F", field: field) else { return nil }
        let value = field.string
        var event = Event(name: "Format", target: field.name, value: value)
        _run(script, &event)
        return event.rc && event.value != value ? event.value : nil
    }

    func assign(_ field: Field, _ value: String) {
        var value = value
        for (trigger, name) in [("K", "Keystroke"), ("V", "Validate")] {
            guard let script = actions.script(trigger, field: field) else { continue }
            var event = Event(name: name, target: field.name, value: value, willCommit: true)
            _run(script, &event)
            guard event.rc else { return }
            value = event.value
        }
        store(field, value)
    }

    func store(_ field: Field, _ value: String) {
        guard !field.isButton else { return store(field, states: field.states(for: value)) }
        guard value != field.string else { return }
        field.fill(value)
        pending = true
    }

    func store(_ field: Field, states: [Bool]) {
        guard states != field.states else { return }
        field.set(states: states)
        pending = true
    }

    func calculateNow() {
        pending = true
        _calculate()
    }

    func navigate(to page: Int) {
        guard doc.pages.indices.contains(page) else { return }
        editor?.navigation.send(page)
    }

    var currentPage: Int {
        current.flatMap(field)?.pages.min() ?? 0
    }

    func jsValue(_ value: Any?) -> JSValue {
        switch value {
        case nil: JSValue(undefinedIn: context)
        case let flag as Bool: JSValue(bool: flag, in: context)
        default: JSValue(object: value, in: context)
        }
    }

    private func _entry(_ editor: DocumentEditor?, _ body: () -> Void) {
        if let editor { self.editor = editor }
        guard !running else { return body() }
        running = true
        defer {
            running = false
            source = nil
        }
        index = nil
        alerts = 0
        guard let editor = self.editor else {
            body()
            return _calculate()
        }
        editor.fill {
            body()
            _calculate()
        }
    }

    private func _widget(_ trigger: String, _ name: String, _ widget: Annot, _ editor: DocumentEditor) {
        self.editor = editor
        guard let script = actions.script(trigger, widget: widget) else { return }
        let field = widget.field
        _entry(editor) {
            var event = Event(name: name, target: field.name, value: field.string)
            _run(script, &event)
        }
    }

    private func _calculate() {
        guard calculate, !calculating else { return }
        calculating = true
        defer {
            calculating = false
            pending = false
        }
        for _ in 0 ..< 8 where pending {
            pending = false
            for field in actions.order {
                guard let script = actions.script("C", field: field) else { continue }
                var event = Event(name: "Calculate", target: field.name, source: source, value: field.string)
                _run(script, &event)
                if event.rc, event.value != field.string { assign(field, event.value) }
            }
        }
    }

    private func _run(_ script: String, _ event: inout Event) {
        guard let bridge else { return }
        let object = JSValue(newObjectIn: context)!
        let target = event.type == "Doc" ? context.globalObject as Any : _object(event.target)
        let source = _object(event.source)
        let values: [String: Any] = [
            "name": event.name, "type": event.type, "value": event.value, "change": event.change, "changeEx": "",
            "willCommit": event.willCommit, "selStart": event.selStart, "selEnd": event.selEnd, "rc": true,
            "targetName": event.target ?? "", "target": target, "source": source
        ]
        for (key, value) in values {
            object.setValue(value, forProperty: key)
        }
        bridge.invokeMethod("push", withArguments: [object])
        let outer = current
        current = event.target ?? outer
        context.evaluateScript(script)
        current = outer
        bridge.invokeMethod("pop", withArguments: [])
        let rc = object.forProperty("rc")
        event.rc = rc.map { $0.isBoolean || $0.isNumber ? $0.toBool() : true } ?? true
        event.value = Self.text(object.forProperty("value"))
        event.change = Self.text(object.forProperty("change"))
        event.selStart = Int(object.forProperty("selStart")?.toInt32() ?? 0)
        event.selEnd = Int(object.forProperty("selEnd")?.toInt32() ?? 0)
    }

    private func _object(_ name: String?) -> Any {
        name.flatMap { bridge?.invokeMethod("field", withArguments: [$0]) } ?? NSNull()
    }

    private func _index() -> (fields: [String: Field], names: [String]) {
        if let index { return index }
        let fields = doc.fields.filter { $0.kind != nil && !$0.name.isEmpty }
        let built = (Dictionary(fields.map { ($0.name, $0) }) { first, _ in first }, fields.map(\.name))
        index = built
        return built
    }

    private func _install() {
        let host = JSValue(newObjectIn: context)!
        let has: @convention(block) (String) -> Bool = { [weak self] name in
            MainActor.assumeIsolated { self.map { !$0.group(name).isEmpty } ?? false }
        }
        let get: @convention(block) (String, String) -> JSValue? = { [weak self] name, prop in
            MainActor.assumeIsolated { self?.property(name, prop) }
        }
        let set: @convention(block) (String, String, JSValue) -> Void = { [weak self] name, prop, value in
            MainActor.assumeIsolated { self?.setProperty(name, prop, value) }
        }
        let call: @convention(block) (String, String, JSValue) -> JSValue? = { [weak self] name, method, args in
            MainActor.assumeIsolated { self?.call(name, method, args.toArray() ?? []) }
        }
        let doc: @convention(block) (String, JSValue) -> JSValue? = { [weak self] method, args in
            MainActor.assumeIsolated { self?.docCall(method, args.toArray() ?? []) }
        }
        let docGet: @convention(block) (String) -> JSValue? = { [weak self] prop in
            MainActor.assumeIsolated { self?.docProperty(prop) }
        }
        let docSet: @convention(block) (String, JSValue) -> Void = { [weak self] prop, value in
            MainActor.assumeIsolated { self?.setDocProperty(prop, value) }
        }
        let alert: @convention(block) (String, Double, Double, String) -> Double = { [weak self] message, icon, type, title in
            MainActor.assumeIsolated { Double(self?._alert(Alert(message: message, title: title, icon: Int(icon), type: Int(type))) ?? 1) }
        }
        let beep: @convention(block) () -> Void = { NSSound.beep() }
        let println: @convention(block) (String) -> Void = { [weak self] message in
            MainActor.assumeIsolated { self?.println(message) }
        }
        let blocks: [String: Any] = [
            "has": has, "get": get, "set": set, "call": call, "doc": doc, "docGet": docGet, "docSet": docSet, "alert": alert,
            "beep": beep, "println": println
        ]
        for (key, block) in blocks {
            host.setValue(block, forProperty: key)
        }
        let info = Bundle.main.infoDictionary
        let names: [String: Any] = [
            "fieldProperties": FormLibrary.fieldProperties, "fieldMethods": FormLibrary.fieldMethods,
            "docMethods": FormLibrary.docMethods, "docProperties": FormLibrary.docProperties,
            "app": [
                "language": "ENU", "platform": "MAC", "viewerType": info?["CFBundleName"] as? String ?? "",
                "viewerVersion": Double(info?["CFBundleShortVersionString"] as? String ?? "") ?? 1
            ]
        ]
        let global = context.globalObject!
        global.setValue(host, forProperty: "__host")
        global.setValue(names, forProperty: "__names")
        for (key, text) in FormLibrary.strings {
            global.setValue(text, forProperty: key)
        }
        for script in [FormLibrary.bridge, FormLibrary.util, FormLibrary.constants, FormLibrary.aform] {
            context.evaluateScript(script)
        }
        bridge = global.forProperty("__bridge")
        global.deleteProperty("__bridge")
    }

    private func _alert(_ alert: Alert) -> Int {
        alerts += 1
        return alerts > Self.alertLimit ? 1 : present(alert)
    }

    private static func _replace(_ text: String, _ range: NSRange, _ change: String) -> (text: String, caret: Int) {
        ((text as NSString).replacingCharacters(in: range, with: change), range.location + (change as NSString).length)
    }

    static func text(_ value: JSValue?) -> String {
        guard let value, !value.isUndefined, !value.isNull else { return "" }
        return value.toString() ?? ""
    }

    private typealias _Terminate = @convention(c) (JSContextRef?, UnsafeMutableRawPointer?) -> Bool
    private typealias _SetLimit = @convention(c) (JSContextGroupRef?, Double, _Terminate?, UnsafeMutableRawPointer?) -> Void

    private static func _limit(_ context: JSContext) {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "JSContextGroupSetExecutionTimeLimit") else { return }
        unsafeBitCast(symbol, to: _SetLimit.self)(JSContextGetGroup(context.jsGlobalContextRef), limit, { _, _ in true }, nil)
    }

    private static func _present(_ alert: Alert) -> Int {
        let panel = NSAlert()
        panel.alertStyle = alert.icon == 0 ? .critical : alert.icon == 3 ? .informational : .warning
        panel.messageText = alert.title.isEmpty ? alert.message : alert.title
        panel.informativeText = alert.title.isEmpty ? "" : alert.message
        let ok = String(localized: "OK"), cancel = String(localized: "Cancel"), yes = String(localized: "Yes"), no = String(localized: "No")
        let buttons: [(String, Int)] = switch alert.type {
        case 1: [(ok, 1), (cancel, 2)]
        case 2: [(yes, 4), (no, 3)]
        case 3: [(yes, 4), (no, 3), (cancel, 2)]
        default: [(ok, 1)]
        }
        buttons.forEach { panel.addButton(withTitle: $0.0) }
        let index = panel.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        return buttons.indices.contains(index) ? buttons[index].1 : 1
    }
}
