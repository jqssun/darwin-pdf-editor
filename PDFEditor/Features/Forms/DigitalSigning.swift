#if os(macOS)
import AppKit
import SecurityInterface
#else
import UIKit
#endif

struct DigitalStamp: Art {
    let signer: String
    let date: Date

    func draw(in rect: CGRect, context: CGContext) {
        let text = String(localized: "Digitally signed by \(signer)") + "\n" + date.formatted(date: .abbreviated, time: .shortened)
        let box = rect.insetBy(dx: 2, dy: 2)
        let styled = { (size: CGFloat) in
            NSAttributedString(string: text, attributes: [
                .font: PlatformFont.systemFont(ofSize: size), NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(
                    gray: 0,
                    alpha: 1
                )
            ])
        }
        var size = min(box.height / 2.6, 14)
        while size > 4, FreeTextLayout.size(of: styled(size), maxWidth: .greatestFiniteMagnitude).width > box.width {
            size -= 0.5
        }
        FreeTextLayout.draw(styled(size), in: box, context: context)
    }
}

@MainActor
final class DigitalSigning {
    private final class _Queue: @unchecked Sendable {
        var items: [Int: DigitalSignature.Pending] = [:]
        weak var undo: UndoManager?
    }

    private unowned let doc: Doc
    private let queue = _Queue()
    private var verified: (base: ObjectIdentifier?, checks: Task<[SignatureCheck], Never>)?

    init(doc: Doc) {
        self.doc = doc
        doc.finishers.append { [queue] doc, data in try Self._finish(data, doc: doc, queue: queue) }
    }

    var checks: [SignatureCheck] {
        get async {
            let base = doc.store.reader.map(ObjectIdentifier.init)
            if let verified, verified.base == base { return await verified.checks.value }
            let signed = DigitalSignature.signed(in: doc)
            let data = doc.store.reader?.bytes
            let checks = Task.detached { data.map { DigitalSignature.checks(signed, in: $0) } ?? [] }
            verified = (base, checks)
            return await checks.value
        }
    }

    func check(for widget: Annot) async -> SignatureCheck? {
        let name = widget.field.name
        return await checks.first { $0.field == name }
    }

    var isPending: Bool {
        !_live.isEmpty
    }

    func accepts(_ widget: Annot, on presenter: Presenter?) -> Bool {
        let field = widget.field.num
        guard _live.contains(where: { $0.field != field }) else { return true }
        Self.notify(
            String(localized: "Signature pending"),
            info: String(localized: "Save to apply the pending signature before signing again."),
            on: presenter
        )
        return false
    }

    func place(_ identity: SecIdentity, into widget: Annot, editor: DocumentEditor) {
        let field = widget.field
        guard field.kind == .signature, accepts(widget, on: editor.presenter) else { return }
        let stamp = DigitalStamp(signer: identity.certificate?.summary ?? "", date: Date())
        let marker = Data((0 ..< 16).map { _ in UInt8.random(in: 0 ... 255) })
        var sig = 0
        editor.perform(String(localized: "Add Signature")) {
            editor.remove(SignaturePlacement.signatures(in: widget), name: String(localized: "Add Signature"))
            let ref = editor.store.add(.dict(DigitalSignature.dictionary(for: field, identity: identity, date: stamp.date, marker: marker)))
            sig = ref.ref ?? 0
            field.value = ref
            if let form = Appearance.form(widget.rect, in: editor.store, draw: { stamp.draw(in: widget.slot, context: $0) }) {
                widget.setAppearance(form)
            }
            doc.updateForm { $0["SigFlags"] = .int(3) }
            field.locked.forEach { $0.flags.insert(.readOnly) }
        }
        queue.items[widget.num] = DigitalSignature.Pending(field: field.num, sig: sig, marker: marker, identity: identity)
        queue.undo = editor.undoManager
    }

    private var _live: [DigitalSignature.Pending] {
        Self._live(queue, doc: doc)
    }

    private nonisolated static func _live(_ queue: _Queue, doc: Doc) -> [DigitalSignature.Pending] {
        let store = doc.store
        return queue.items.values.filter { store.dict(store.ref($0.field))["V"]?.ref == $0.sig }
    }

    private nonisolated static func _finish(_ data: Data, doc: Doc, queue: _Queue) throws -> Data {
        let live = _live(queue, doc: doc)
        guard !live.isEmpty else { return data }
        var out = data
        for item in live {
            out = try DigitalSignature.sign(out, item)
        }
        queue.items = [:]
        try doc.rebase(out)
        DispatchQueue.main.async { queue.undo?.removeAllActions() }
        return out
    }

    static func lines(for check: SignatureCheck) -> [String] {
        var lines = [String(localized: "Signed by \(check.signer ?? String(localized: "unknown signer"))")]
        if let date = check.date {
            lines.append(date.formatted(date: .abbreviated, time: .standard))
        }
        lines.append(check.intact ? String(localized: "Signature is valid") : String(localized: "Signature is invalid"))
        if check.intact, !check.trusted {
            lines.append(String(localized: "Certificate is not trusted"))
        }
        if check.intact, !check.complete {
            lines.append(String(localized: "Document was changed after signing"))
        }
        return lines
    }

    static func sign(_ widget: Annot, editor: DocumentEditor) {
        guard editor.formFiller.signing.accepts(widget, on: editor.presenter) else { return }
        #if os(macOS)
        guard let identity = _choose() else { return }
        _sign(identity, into: widget, editor: editor)
        #else
        let presenter = editor.presenter
        Sheet.present(on: presenter) { close in
            IdentityPicker(presenter: presenter) { identity in
                close()
                if let identity { _sign(identity, into: widget, editor: editor) }
            }
        }
        #endif
    }

    static func confirmBreaking(_ doc: Doc, on presenter: Presenter?) async -> Bool {
        guard doc.isSigned else { return true }
        return await _ask(String(localized: "This operation will break all existing signatures."), on: presenter)
    }

    static func confirmChange(_ doc: Doc, on presenter: Presenter?) async -> Bool {
        guard doc.isSigned else { return true }
        return await _ask(String(localized: "Signature checks will show that the document was changed after signing."), on: presenter)
    }

    static func confirmChange(_ editor: DocumentEditor, then change: @escaping () -> Void) {
        guard editor.doc.isSigned else { return change() }
        Task {
            if await confirmChange(editor.doc, on: editor.presenter) { change() }
        }
    }

    private static func _ask(_ info: String, on presenter: Presenter?) async -> Bool {
        await Confirm.ask(
            String(localized: "This file is protected with digital signature"),
            info: info,
            action: String(localized: "Continue"),
            on: presenter
        )
    }

    static var identities: [SecIdentity] {
        DigitalSignature.keychain(kSecClassIdentity)
    }

    private static func _sign(_ identity: SecIdentity, into widget: Annot, editor: DocumentEditor) {
        editor.formFiller.signing.place(identity, into: widget, editor: editor)
        MenuSender.send(MainMenu.save, tag: 0, from: editor.host as? PlatformView)
    }

    #if os(macOS)
    static func notify(_ message: String, info: String, on presenter: Presenter?) {
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = info
        alert.runModal()
    }

    private static func _choose() -> SecIdentity? {
        let identities = Self.identities
        guard !identities.isEmpty else {
            notify(
                String(localized: "No signing certificates"),
                info: String(localized: "Signing digitally requires a certificate with its private key in the keychain."),
                on: nil
            )
            return nil
        }
        guard let panel = SFChooseIdentityPanel.shared() else { return nil }
        panel.setAlternateButtonTitle(String(localized: "Cancel"))
        let response = panel.runModal(forIdentities: identities, message: String(localized: "Choose a certificate to sign with."))
        guard response == NSApplication.ModalResponse.OK.rawValue else { return nil }
        return panel.identity()?.takeUnretainedValue()
    }
    #else
    static func notify(_ message: String, info: String, on presenter: Presenter?) {
        Task { _ = await AlertPanel.show(message, info: info, buttons: [String(localized: "OK")], on: presenter) }
    }
    #endif
}
