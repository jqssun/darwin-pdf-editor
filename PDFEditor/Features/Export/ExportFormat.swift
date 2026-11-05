import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import UIKit
#endif

enum ExportFormat: String, CaseIterable, Identifiable {
    #if os(macOS)
    case word
    #endif
    case text, rtf, html, png, jpg

    static let lastKey = "PDFEditor.export.format"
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
        #if os(macOS)
        case .word: String(localized: "Word 2007 (.docx) Document")
        #endif
        case .text: String(localized: "Plain Text")
        case .rtf: String(localized: "Rich Text Document (.rtf)")
        case .html: String(localized: "Web Page (.html)")
        case .png: "PNG"
        case .jpg: "JPG"
        }
    }

    var type: UTType {
        switch self {
        #if os(macOS)
        case .word: UTType(filenameExtension: "docx") ?? .data
        #endif
        case .text: .plainText
        case .rtf: .rtf
        case .html: .html
        case .png: .png
        case .jpg: .jpeg
        }
    }

    var documentType: NSAttributedString.DocumentType? {
        switch self {
        #if os(macOS)
        case .word: .officeOpenXML
        #endif
        case .rtf: .rtf
        case .html: .html
        default: nil
        }
    }

    var isImage: Bool {
        self == .png || self == .jpg
    }

    var choices: [ExportFormat] {
        isImage ? [.jpg, .png] : Self.allCases.filter { !$0.isImage }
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

    static var pendingSignature: Self {
        Self(errorDescription: String(localized: "Save the document first to apply its pending digital signature."))
    }

    static var incorrectPassword: Self {
        Self(errorDescription: String(localized: "Incorrect password"))
    }
}
