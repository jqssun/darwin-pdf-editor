import CoreGraphics

enum PDFLookup {
    static func dict(_ dict: CGPDFDictionaryRef, _ key: String) -> CGPDFDictionaryRef? {
        var out: CGPDFDictionaryRef?
        return CGPDFDictionaryGetDictionary(dict, key, &out) ? out : nil
    }

    static func dict(_ array: CGPDFArrayRef, _ index: Int) -> CGPDFDictionaryRef? {
        var out: CGPDFDictionaryRef?
        return CGPDFArrayGetDictionary(array, index, &out) ? out : nil
    }

    static func array(_ dict: CGPDFDictionaryRef, _ key: String) -> CGPDFArrayRef? {
        var out: CGPDFArrayRef?
        return CGPDFDictionaryGetArray(dict, key, &out) ? out : nil
    }

    static func name(_ dict: CGPDFDictionaryRef, _ key: String) -> String? {
        var out: UnsafePointer<CChar>?
        return CGPDFDictionaryGetName(dict, key, &out) ? out.map { String(cString: $0) } : nil
    }

    static func text(_ dict: CGPDFDictionaryRef, _ key: String) -> String? {
        var out: CGPDFStringRef?
        guard CGPDFDictionaryGetString(dict, key, &out), let out else { return nil }
        return CGPDFStringCopyTextString(out) as String?
    }
}
