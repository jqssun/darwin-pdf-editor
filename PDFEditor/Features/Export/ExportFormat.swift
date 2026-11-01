import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum ExportFormat: String, CaseIterable, Identifiable {
    case word, excel, powerPoint, text, rtf, html, png, jpg

    static let lastKey = "lastUsedExportFormat"
    static var offlineHelp: LocalizedStringKey {
        "Needs online conversion, not available"
    }

    static var lastImage: ExportFormat {
        guard let last = UserDefaults.standard.string(forKey: lastKey).flatMap(ExportFormat.init(rawValue:)),
              last.isImage else { return .jpg }
        return last
    }

    var id: Self {
        self
    }

    var title: String {
        switch self {
        case .word: String(localized: "Word 2007 (.docx) Document")
        case .excel: String(localized: "Excel 2007 (.xlsx) Spreadsheet")
        case .powerPoint: String(localized: "PowerPoint 2007 (.pptx) Presentation")
        case .text: String(localized: "Plain Text")
        case .rtf: String(localized: "Rich Text Document (.rtf)")
        case .html: String(localized: "Web Page (.html)")
        case .png: "PNG"
        case .jpg: "JPG"
        }
    }

    var type: UTType {
        switch self {
        case .word: UTType(filenameExtension: "docx") ?? .data
        case .excel: UTType(filenameExtension: "xlsx") ?? .data
        case .powerPoint: UTType(filenameExtension: "pptx") ?? .data
        case .text: .plainText
        case .rtf: .rtf
        case .html: .html
        case .png: .png
        case .jpg: .jpeg
        }
    }

    var documentType: NSAttributedString.DocumentType? {
        switch self {
        case .word: .officeOpenXML
        case .rtf: .rtf
        case .html: .html
        default: nil
        }
    }

    /// requires online conversion
    var isAvailable: Bool {
        self != .excel && self != .powerPoint
    }

    var isImage: Bool {
        self == .png || self == .jpg
    }

    var choices: [ExportFormat] {
        isImage ? [.jpg, .png] : [.word, .text, .rtf, .html]
    }
}

struct ExportError: LocalizedError {
    let errorDescription: String?

    static var noText: Self {
        Self(
            errorDescription: String(
                localized: "This document has no legible text. Try using Scan to detect and extract the text automatically."
            )
        )
    }

    static var cannotFlatten: Self {
        Self(errorDescription: String(localized: "This document cannot be flattened"))
    }

    static var noSummary: Self {
        Self(
            errorDescription: String(
                localized: "There are no annotations with text. Annotation summary works with Highlight, Underline, Text, and Note annotations."
            )
        )
    }

    static var mergeFailed: Self {
        Self(errorDescription: String(localized: "Documents merge failed"))
    }

    static var incorrectPassword: Self {
        Self(errorDescription: String(localized: "Incorrect password"))
    }
}
