#if os(macOS)
import AppKit
#endif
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

    var present: (@MainActor (Alert) -> Int)?
    var println: @MainActor (String) -> Void = { FormScripts.logger.info("\($0)") }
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
    private var replay = _Replay()

    init?(doc: Doc, opening: Bool = true) {
        let actions = FormActions(doc: doc)
        guard !actions.isEmpty, let context = JSContext() else { return nil }
        self.doc = doc
        self.actions = actions
        self.context = context
        Self._limit(context)
        context.exceptionHandler = { [weak self] _, error in
            let message = error?.toString() ?? ""
            MainActor.assumeIsolated { if self?.replay.asked == false { self?.println(message) } }
        }
        _install()
        if opening { _open() }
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
        _replayable(editor) { [unowned self] in
            source = field.name
            if value != field.string { assign(field, value) }
        }
    }

    func check(_ field: Field, states: [Bool], editor: DocumentEditor) {
        _replayable(editor) { [unowned self] in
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
        _replayable(editor) { [unowned self] in pending = true }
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

    private func _open() {
        _replayable(nil) { [unowned self] in
            for script in actions.document {
                var event = Event(name: "Open", type: "Doc")
                _run(script, &event)
            }
        }
    }

    private func _replayable(_ editor: DocumentEditor?, _ body: @escaping () -> Void) {
        _entry(editor, again: { [weak self] in self?._replayable(editor, body) }, body)
    }

    private func _entry(_ editor: DocumentEditor?, again: (() -> Void)? = nil, _ body: () -> Void) {
        if let editor { self.editor = editor }
        guard !running else { return body() }
        running = true
        replay.again = again
        defer {
            running = false
            source = nil
            replay = _Replay()
        }
        index = nil
        alerts = 0
        guard let editor = self.editor else {
            body()
            return _calculate()
        }
        try? editor.perform(FormFiller.fillName) {
            body()
            _calculate()
            if replay.asked { throw _Abort() }
        }
    }

    private func _widget(_ trigger: String, _ name: String, _ widget: Annot, _ editor: DocumentEditor) {
        self.editor = editor
        guard let script = actions.script(trigger, widget: widget) else { return }
        let field = widget.field
        _replayable(editor) { [unowned self] in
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
        lazy var live = Set(doc.fields)
        for _ in 0 ..< 8 where pending {
            pending = false
            for field in actions.order where live.contains(field) {
                guard let script = actions.script("C", field: field) else { continue }
                var event = Event(name: "Calculate", target: field.name, source: source, value: field.string)
                _run(script, &event)
                if event.rc, event.value != field.string { assign(field, event.value) }
            }
        }
    }

    private func _run(_ script: String, _ event: inout Event) {
        guard let bridge, !replay.asked else { return event.rc = false }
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
        let outer = (current, replay.refused)
        current = event.target ?? outer.0
        replay.refused = false
        context.evaluateScript(script)
        let refused = replay.refused
        (current, replay.refused) = outer
        bridge.invokeMethod("pop", withArguments: [])
        let rc = object.forProperty("rc")
        event.rc = !replay.asked && !refused && rc.map { $0.isBoolean || $0.isNumber ? $0.toBool() : true } ?? true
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
        let alert: @convention(block) (String, JSValue, JSValue, String) -> Double = { [weak self] message, icon, type, title in
            MainActor.assumeIsolated {
                Double(self?._alert(Alert(message: message, title: title, icon: Int(icon.toInt32()), type: Int(type.toInt32()))) ?? 1)
            }
        }
        let beep: @convention(block) () -> Void = { MainActor.assumeIsolated { Platform.beep() } }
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
        guard alerts <= Self.alertLimit else { return 1 }
        if let present { return present(alert) }
        #if os(macOS)
        return Self._present(alert)
        #else
        return _ask(alert)
        #endif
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

    fileprivate nonisolated static func _buttons(_ type: Int) -> [(String, Int)] {
        let ok = String(localized: "OK"), cancel = String(localized: "Cancel"), yes = String(localized: "Yes"), no = String(localized: "No")
        return switch type {
        case 1: [(ok, 1), (cancel, 2)]
        case 2: [(yes, 4), (no, 3)]
        case 3: [(yes, 4), (no, 3), (cancel, 2)]
        default: [(ok, 1)]
        }
    }

    private static func _pick(_ buttons: [(String, Int)], _ index: Int) -> Int {
        buttons.indices.contains(index) ? buttons[index].1 : 1
    }

    private struct _Replay {
        var again: (() -> Void)?
        var answers: [Int] = []
        var used = 0
        var asked = false
        var refused = false
    }

    private struct _Abort: Error {}

    #if os(macOS)
    private static func _present(_ alert: Alert) -> Int {
        let panel = NSAlert()
        panel.alertStyle = NSAlert.Style(alert.style)
        panel.messageText = alert.heading
        panel.informativeText = alert.info
        let buttons = _buttons(alert.type)
        buttons.forEach { panel.addButton(withTitle: $0.0) }
        return _pick(buttons, panel.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue)
    }
    #else
    private func _ask(_ alert: Alert) -> Int {
        if replay.used < replay.answers.count {
            replay.used += 1
            return replay.answers[replay.used - 1]
        }
        let buttons = Self._buttons(alert.type)
        let fallback = alert.fallback
        guard !replay.asked else { return fallback }
        guard buttons.count > 1, let again = replay.again else {
            if buttons.count > 1 {
                replay.refused = true
            } else if replay.again != nil {
                replay.answers.append(fallback)
                replay.used += 1
            }
            Self._show(alert, [String(localized: "OK")], on: editor?.presenter) { _ in }
            return fallback
        }
        replay.asked = true
        context.exception = JSValue(newErrorFromMessage: "", in: context)
        let recorded = replay.answers
        Self._show(alert, buttons.map(\.0), on: editor?.presenter) { [weak self] index in
            self?.replay.answers = recorded + [Self._pick(buttons, index)]
            again()
        }
        return fallback
    }

    private static var _shown: Task<Void, Never>?

    private static func _show(_ alert: Alert, _ buttons: [String], on presenter: Presenter?, then: @escaping @MainActor (Int) -> Void) {
        let previous = _shown
        _shown = Task {
            await previous?.value
            then(await AlertPanel.show(alert.heading, info: alert.info, buttons: buttons, style: alert.style, on: presenter).index)
        }
    }
    #endif
}

extension FormScripts.Alert {
    var fallback: Int {
        FormScripts._buttons(type).last?.1 ?? 1
    }

    var heading: String {
        title.isEmpty ? message : title
    }

    var info: String {
        title.isEmpty ? "" : message
    }

    var style: AlertStyle {
        icon == 0 ? .critical : icon == 3 ? .informational : .warning
    }
}
