import Foundation

extension MCPTool {
    static let all: [MCPTool] = lifecycle + annotations + forms + structure + content + [measure, catalog] + raw

    static let instructions = """
    Quartzsmith is a PDF editor. Tools work on the documents that are open in it. Changes are autosaved. A call is one undo \
    step. A failed call leaves the document as it was.

    document is the name or path of an open document, only needed if there are several.

    Most tools are named after the PDF object they are for. The usual annotation Subtypes have one each (Text is a sticky note, \
    FreeText a text box) and so do the form field types Tx, Btn, Ch and Sig. Those add and change things. Annots and AcroForm are \
    for listing and deleting, and for changing many annotations at once or filling in a form.

    Less obvious ones: Contents (text and images of the page itself), Info (title, author, language), Catalog (how the document \
    opens), OCProperties (layers), Threads (articles), Pagination (page numbers, Bates numbers, headers, footers), ScanTool \
    (scans, OCR), trailer and obj (raw PDF objects). Rendering gives you a picture of a page, handy to see how a change came out.

    - page and pages count from 0
    - coordinates are in points, y goes up, and the origin is usually the bottom left of MediaBox. Rectangles are [llx lly urx \
    ury]
    - colors have 1, 3 or 4 numbers from 0 to 1 (gray, RGB, CMYK)
    - annotations and fields: page adds one, obj (one object number or several) changes existing ones and ignores page. Keys you \
    do not pass stay the same, also inside BS, MK and so on, null removes optional ones. pages adds one per page, skipped has the \
    pages where text was not found
    - leave out op to get a list. Annots, Pages, Outlines and OCProperties also change things without op if you pass keys, \
    Contents adds and edits, Pagination adds
    - long lists end with a nextCursor. Repeat the call with it as cursor to get the next part, without op or changes. Editing in \
    between shifts the positions
    - names are written without the slash, references as object numbers. The tools trailer and obj, and parameters marked qpdf \
    JSON, use the notation of qpdf --json instead: "/Name", "u:text", "b:hex", "1 0 R", {"/Key": ...} and for streams {"stream": \
    {"dict": {...}, "text": "..."}}, or "data" with base64. The other tools give you such values back in plain form, without \
    slashes and prefixes
    - flags (F, Ff): {"Print": true} changes one flag, an array of names or a bit mask replaces them all
    - new annotations get the color, fill, opacity and border set in the app unless you pass C, IC, CA, ca or BS
    - QuadPoints from findString can be used in Link, Redact, Highlight etc.
    - a destination is a page index or an array like [0, "XYZ", left, top, zoom], any of those three can be null

    The app is sandboxed. It can read open documents and the MCP folder (the documents tool returns its path). New files go there \
    too, relative paths start there, and existing files are overwritten.
    """
}
