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
}

struct ProtectionDraft {
    var permissions: CGPDFAccessPermissions
    var locks = false
    var user = ""
    var userCheck = ""
    var owner = ""
    var ownerCheck = ""

    subscript(permission: Permission) -> Bool {
        get { !permissions.isDisjoint(with: permission.flags) }
        set { if newValue { permissions.formUnion(permission.flags) } else { permissions.subtract(permission.flags) } }
    }

    var protection: PDFStore.Protection {
        let user = locks ? user : ""
        return user.isEmpty && owner.isEmpty ? .none : .password(user: user, owner: owner, permissions: permissions)
    }

    var problem: String? {
        if locks, user.isEmpty { return String(localized: "Password is empty") }
        if locks, user != userCheck { return String(localized: "Passwords do not match") }
        if owner != ownerCheck { return String(localized: "Owner passwords do not match") }
        guard permissions != .all else { return nil }
        if owner.isEmpty { return String(localized: "Owner password is needed to restrict permissions") }
        if locks, owner == user { return String(localized: "Owner password must differ from open password") }
        return nil
    }
}
