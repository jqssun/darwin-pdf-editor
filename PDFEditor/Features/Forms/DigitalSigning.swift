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
    private var verified: (base: ObjectIdentifier?, checks: [SignatureCheck])?

    init(doc: Doc) {
        self.doc = doc
        doc.finishers.append { [queue] doc, data in try Self._finish(data, doc: doc, queue: queue) }
    }

    var checks: [SignatureCheck] {
        let base = doc.store.reader.map(ObjectIdentifier.init)
        if let verified, verified.base == base { return verified.checks }
        let checks = DigitalSignature.checks(in: doc)
        verified = (base, checks)
        return checks
    }

    func check(for widget: Annot) -> SignatureCheck? {
        let name = widget.field.name
        return checks.first { $0.field == name }
    }

    var isPending: Bool {
        !_live.isEmpty
    }

    func accepts(_ widget: Annot) -> Bool {
        let field = widget.field.num
        guard _live.contains(where: { $0.field != field }) else { return true }
        Self.notify(
            String(localized: "Signature pending"),
            info: String(localized: "Save to apply the pending signature before signing again.")
        )
        return false
    }

    func place(_ identity: SecIdentity, into widget: Annot, editor: DocumentEditor) {
        let field = widget.field
        guard field.kind == .signature, accepts(widget) else { return }
        let stamp = DigitalStamp(signer: identity.certificate?.summary ?? "", date: Date())
        let marker = Data((0 ..< 16).map { _ in UInt8.random(in: 0 ... 255) })
        var sig = 0
        editor.fill(String(localized: "Add Signature")) {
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
        guard editor.formFiller.signing.accepts(widget) else { return }
        #if os(macOS)
        guard let identity = _choose() else { return }
        _sign(identity, into: widget, editor: editor)
        #else
        Sheet.present { close in
            IdentityPicker { identity in
                close()
                if let identity { _sign(identity, into: widget, editor: editor) }
            }
        }
        #endif
    }

    static func confirmBreaking(_ doc: Doc) async -> Bool {
        guard doc.isSigned else { return true }
        return await Confirm.ask(
            String(localized: "This file is protected with digital signature"),
            info: String(localized: "This operation will break all existing signatures. Would you like to continue?"),
            action: String(localized: "Continue")
        )
    }

    static var identities: [SecIdentity] {
        DigitalSignature.keychain(kSecClassIdentity)
    }

    private static func _sign(_ identity: SecIdentity, into widget: Annot, editor: DocumentEditor) {
        editor.formFiller.signing.place(identity, into: widget, editor: editor)
        #if os(macOS)
        NSApp.sendAction(MainMenu.save, to: nil, from: nil)
        #else
        UIApplication.shared.sendAction(
            MainMenu.save,
            to: (editor.host as? UIView)?.target(forAction: MainMenu.save, withSender: nil),
            from: nil,
            for: nil
        )
        #endif
    }

    #if os(macOS)
    static func notify(_ message: String, info: String) {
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
                info: String(localized: "Add a certificate with its private key to your keychain to sign digitally.")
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
    static func notify(_ message: String, info: String) {
        Task { _ = await Alert.show(message, info: info, buttons: [String(localized: "OK")]) }
    }
    #endif
}
