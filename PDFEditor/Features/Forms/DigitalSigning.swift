import AppKit
import PDFKit
import SecurityInterface

extension PDFAnnotationKey {
    static let digitalField = PDFAnnotationKey(rawValue: "/" + DigitalSignature.tag)
}

final class DigitalStamp: Art, @unchecked Sendable {
    let field: String
    let identity: SecIdentity
    let signer: String
    let date: Date
    var failed = false

    init(field: String, identity: SecIdentity, signer: String, date: Date) {
        self.field = field
        self.identity = identity
        self.signer = signer
        self.date = date
    }

    static func all(in document: PDFDocument) -> [DigitalStamp] {
        (0 ..< document.pageCount).flatMap { document.page(at: $0)?.annotations ?? [] }
            .compactMap { ($0 as? StyledAnnotation)?.art as? DigitalStamp }
    }

    func draw(in rect: CGRect, context: CGContext) {
        guard !failed else { return }
        let text = String(localized: "Digitally signed by \(signer)") + "\n" + date.formatted(date: .abbreviated, time: .shortened)
        let box = rect.insetBy(dx: 2, dy: 2)
        let styled = { (size: CGFloat) in
            NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: size), .foregroundColor: NSColor.black])
        }
        var size = min(box.height / 2.6, 14)
        while size > 4, FreeTextLayout.size(of: styled(size), maxWidth: .greatestFiniteMagnitude).width > box.width {
            size -= 0.5
        }
        FreeTextLayout.draw(styled(size), in: box, context: context)
    }
}

@MainActor
enum DigitalSigning {
    static func check(for widget: PDFAnnotation, in document: PDFDocument) -> SignatureCheck? {
        guard let name = FormField(widget, in: document)?.name else { return nil }
        return document.signatures?.checks.first { $0.field == name }
    }

    static func isApplied(_ annotation: PDFAnnotation) -> Bool {
        guard let stamp = (annotation as? StyledAnnotation)?.art as? DigitalStamp,
              let document = annotation.page?.document else { return false }
        return document.signatures?.fields.contains(stamp.field) == true
    }

    static func items(for check: SignatureCheck) -> [NSMenuItem] {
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
        return lines.map { NSMenuItem(title: $0, action: nil, keyEquivalent: "") }
    }

    static func sign(_ widget: PDFAnnotation, editor: DocumentEditor) {
        guard let identity = _choose() else { return }
        place(identity, into: widget, editor: editor)
        NSApp.sendAction(#selector(NSDocument.save(_:)), to: nil, from: nil)
    }

    static func place(_ identity: SecIdentity, into widget: PDFAnnotation, editor: DocumentEditor) {
        guard let field = FormField(widget, in: editor.document) else { return }
        var cert: SecCertificate?
        SecIdentityCopyCertificate(identity, &cert)
        let stamp = StyledAnnotation(bounds: widget.bounds.insetBy(dx: 2, dy: 2), forType: .stamp, withProperties: nil)
        stamp.art = DigitalStamp(
            field: field.name,
            identity: identity,
            signer: cert.flatMap { SecCertificateCopySubjectSummary($0) as String? } ?? "",
            date: Date()
        )
        stamp.setValue(NSNumber(value: SignatureType.mine.rawValue), forAnnotationKey: .signType)
        stamp.setValue(field.name, forAnnotationKey: .digitalField)
        SignaturePlacement.fill(widget, with: stamp, editor: editor)
    }

    static func confirmBreaking(_ document: PDFDocument) -> Bool {
        let signed = document.signatures?.fields.isEmpty == false || DigitalStamp.all(in: document).contains { !$0.failed }
        guard signed else { return true }
        let alert = NSAlert()
        alert.messageText = String(localized: "This file is protected with digital signature")
        alert.informativeText = String(localized: "This operation will break all existing signatures. Would you like to continue?")
        alert.addButton(withTitle: String(localized: "Continue"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    private static func _choose() -> SecIdentity? {
        var items: CFTypeRef?
        let query = [kSecClass: kSecClassIdentity, kSecMatchLimit: kSecMatchLimitAll, kSecReturnRef: true] as CFDictionary
        let identities = SecItemCopyMatching(query, &items) == errSecSuccess ? items as? [SecIdentity] ?? [] : []
        guard !identities.isEmpty else {
            let alert = NSAlert()
            alert.messageText = String(localized: "No signing certificates")
            alert.informativeText = String(localized: "Add a certificate with its private key to your keychain to sign digitally.")
            alert.runModal()
            return nil
        }
        guard let panel = SFChooseIdentityPanel.shared() else { return nil }
        panel.setAlternateButtonTitle(String(localized: "Cancel"))
        let response = panel.runModal(forIdentities: identities, message: String(localized: "Choose a certificate to sign with."))
        guard response == NSApplication.ModalResponse.OK.rawValue else { return nil }
        return panel.identity()?.takeUnretainedValue()
    }
}
