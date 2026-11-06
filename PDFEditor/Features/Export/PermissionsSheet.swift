import CoreGraphics
import SwiftUI

enum Permission: CaseIterable, Identifiable {
    case printing
    case copying
    case changes
    case assembly
    case commenting
    case accessibility
    case forms

    var id: Self {
        self
    }

    var title: LocalizedStringKey {
        switch self {
        case .printing: "Printing"
        case .copying: "Copying Text or Graphics"
        case .changes: "Changing Document Attributes"
        case .assembly: "Inserting, Rotating, or Deleting Pages"
        case .commenting: "Adding Annotations or Signatures"
        case .accessibility: "Text Extraction for Accessibility"
        case .forms: "Filling in Existing Form Fields"
        }
    }

    var flags: CGPDFAccessPermissions {
        switch self {
        case .printing: [.allowsLowQualityPrinting, .allowsHighQualityPrinting]
        case .copying: .allowsContentCopying
        case .changes: .allowsDocumentChanges
        case .assembly: .allowsDocumentAssembly
        case .commenting: .allowsCommenting
        case .accessibility: .allowsContentAccessibility
        case .forms: .allowsFormFieldEntry
        }
    }

    func allowed(in permissions: CGPDFAccessPermissions) -> Bool {
        !permissions.isDisjoint(with: flags)
    }
}

struct PermissionsSheet: View {
    @State var permissions: CGPDFAccessPermissions
    let close: (PDFStore.Protection?) -> Void
    @State private var locks = false
    @State private var user = ""
    @State private var userCheck = ""
    @State private var owner = ""
    @State private var ownerCheck = ""

    var body: some View {
        Dialog(
            nil,
            confirm: "Save As…",
            enabled: _problem == nil,
            width: 400,
            onCancel: { close(nil) },
            onConfirm: { close(_protection) }
        ) {
            _fields
        }
    }

    #if os(macOS)
    @ViewBuilder private var _fields: some View {
        Form {
            _openFields
            Divider()
            LabeledContent("Permissions:") {
                VStack(alignment: .leading) { _permissionToggles }
            }
            Divider()
            _ownerFields
        }
        Text(_problem ?? " ")
            .font(.callout)
            .foregroundStyle(.secondary)
    }

    private static var _password: LocalizedStringKey {
        "Password:"
    }

    private static var _verify: LocalizedStringKey {
        "Verify:"
    }

    private static var _owner: LocalizedStringKey {
        "Owner Password:"
    }
    #else
    @ViewBuilder private var _fields: some View {
        Section { _openFields }
        Section("Permissions") { _permissionToggles }
        Section {
            _ownerFields
        } footer: {
            if let problem = _problem { Text(problem) }
        }
    }

    private static var _password: LocalizedStringKey {
        "Password"
    }

    private static var _verify: LocalizedStringKey {
        "Verify"
    }

    private static var _owner: LocalizedStringKey {
        "Owner Password"
    }
    #endif

    @ViewBuilder private var _openFields: some View {
        Toggle("Require Password to Open Document", isOn: $locks)
        Group {
            SecureField(Self._password, text: $user)
            SecureField(Self._verify, text: $userCheck)
        }
        .disabled(!locks)
    }

    private var _permissionToggles: some View {
        ForEach(Permission.allCases) { Toggle($0.title, isOn: _allows($0)) }
    }

    @ViewBuilder private var _ownerFields: some View {
        SecureField(Self._owner, text: $owner)
        SecureField(Self._verify, text: $ownerCheck)
    }

    private var _protection: PDFStore.Protection {
        let user = locks ? user : ""
        return user.isEmpty && owner.isEmpty ? .none : .password(user: user, owner: owner, permissions: permissions)
    }

    private var _problem: LocalizedStringKey? {
        if locks, user.isEmpty { return "Password is empty" }
        if locks, user != userCheck { return "Passwords do not match" }
        if owner != ownerCheck { return "Owner passwords do not match" }
        guard permissions != .all else { return nil }
        if owner.isEmpty { return "Owner password is needed to restrict permissions" }
        if locks, owner == user { return "Owner password must differ from open password" }
        return nil
    }

    private func _allows(_ permission: Permission) -> Binding<Bool> {
        Binding { permission.allowed(in: permissions) } set: {
            if $0 { permissions.formUnion(permission.flags) } else { permissions.subtract(permission.flags) }
        }
    }
}
