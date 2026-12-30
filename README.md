# Quartzsmith: PDF Editor for iOS & macOS

[![Stars](https://img.shields.io/github/stars/jqssun/darwin-pdf-editor?label=stars&logo=GitHub)](https://github.com/jqssun/darwin-pdf-editor)
[![GitHub](https://img.shields.io/github/downloads/jqssun/darwin-pdf-editor/total?label=GitHub&logo=GitHub)](https://github.com/jqssun/darwin-pdf-editor/releases)
[![license](https://img.shields.io/badge/License-AGPLv3-blue.svg)](LICENSE)
[![build](https://img.shields.io/github/actions/workflow/status/jqssun/darwin-pdf-editor/build.yml?label=build)](https://github.com/jqssun/darwin-pdf-editor/actions/workflows/build.yml)
[![release](https://img.shields.io/github/v/release/jqssun/darwin-pdf-editor)](https://github.com/jqssun/darwin-pdf-editor/releases)

Quartzsmith is a full-fledged high-performance PDF editor for iOS and macOS. It gives you complete control over the page content, annotations, form fields, and encryption. It also uses a highly optimized rendering engine based on Core Graphics that makes it the fastest viewer available on the App Store.

It's been made to be entirely spec-compliant and work with all mainstream editors. All features run entirely offline on the device. Edited text is able to keep fonts embedded where possible. Saving a document allows incremental updates to the original file, and therefore existing signatures can be left intact. Text recognition and certificate signing are built-in.

[<img height="48" alt="Download on the App Store" src="https://jqssun.github.io/images/badges/apple-app-store.svg">](https://apps.apple.com/app/id6849199821)
[<img height="48" alt="Get it on GitHub" src="https://jqssun.github.io/images/badges/github.svg">](https://github.com/jqssun/darwin-pdf-editor/releases/latest/download/Quartzsmith.dmg)

| Annotations | Contents | Forms | Measure |
| :---: | :---: | :---: | :---: |
| <img src="fastlane/screenshots/macos/en-US/Mac-1.png" alt="Annotations" width="200"> | <img src="fastlane/screenshots/macos/en-US/Mac-2.png" alt="Contents" width="200"> | <img src="fastlane/screenshots/macos/en-US/Mac-3.png" alt="Forms" width="200"> | <img src="fastlane/screenshots/macos/en-US/Mac-4.png" alt="Measure" width="200"> |

## Features

- Edit text in page content with existing fonts where possible
- Move, resize, rotate, crop, replace, or delete images in page content
- Redact text, vector graphics, or pixels
- Annotate with markup, pen, shapes, text boxes, notes, stamps, or links which render the same as other viewers and remain editable in them
- Create or fill every type of form field, with JavaScript and hybrid XFA support
- Sign with timestamps, verify signatures, or encrypt and set permissions
- Insert, delete, rotate, extract, resize, label, merge, or perform OCR on pages
- Add headers, footers, page numbers, or Bates numbers which remain editable
- Calibrate and measure distance, perimeter, or area to exact scale

## Agent Access

Quartzsmith includes an optional [Model Context Protocol](https://modelcontextprotocol.io) server that is off by default. To use it, turn on MCP Server in Settings. The server listens on `http://127.0.0.1:7337/mcp` by default. Connected agents can read and edit the documents open in the app. Tool calls that modify the document can be reverted. The tools cover all available features. This includes annotations, form fields, page content, document structure, and raw object access. To add this server to any agent, use:

```bash
export NAME="quartzsmith" URL="http://127.0.0.1:7337/mcp"
opencode mcp add $NAME --url $URL
codex mcp add $NAME --url $URL
claude mcp add --transport http $NAME $URL
gemini mcp add --transport http $NAME $URL
```

## Implementation

Quartzsmith writes PDF files with its own [`object layer`](PDFEditor/Core). Edits are kept as changed objects on top of the original file. Page content is rendered with Core Graphics. Annotations are drawn on an overlay so editing them does not redraw the page. PDFKit is used for text selection and search.

```mermaid
flowchart TD
    subgraph input ["Input"]
        direction TB
        UI["App<br/><small>AppKit + UIKit</small>"]
        MCP["MCP<br/><small>HTTP Server</small>"]
    end

    subgraph features ["Features"]
        direction TB
        Annotations["Annotations<br/><small>markup + shapes</small>"]
        Contents["Contents<br/><small>texts + images<br/>redaction</small>"]
        Forms["Forms<br/><small>AcroForm + XFA<br/>JavaScriptCore</small>"]
        Pages["Pages<br/><small>OCR<br/>...</small>"]
    end

    Editor["DocumentEditor<br/><small>one step per edit</small>"]
    File[("PDF")]

    subgraph core ["Core"]
        direction LR
        Reader["PDFFileReader<br/><small>xref + filters</small>"]
        Art["Appearance<br/><small>annotations + form fields</small>"]
        Builder["PageBuilder<br/><small>page content</small>"]
        Store["PDFStore<br/><small>original objects<br/>+ modified objects</small>"]
        Writer["PDFFileWriter<br/><small>incremental update</small>"]
        Reader --> Store
        Art --> Store
        Builder --> Store
        Store --> Writer
    end

    subgraph display ["Display"]
        direction TB
        Overlay["AnnotationOverlay<br/><small>annotations + fields</small>"]
        Render["ViewportScheduler<br/><small>page content with Core Graphics</small>"]
        Text["Selection + Search<br/><small>PDFKit</small>"]
    end

    input --> features --> Editor --> core --> display
    File <-- "read + write" --> core

    style Store stroke:#FF6D00
```

### Editing Page Content

Pages are parsed into glyphs, paths, images. Edits are written back as a new content stream. Redaction removes the content itself directly.

```mermaid
flowchart TD
    Page["Page<br/><small>content streams + resources</small>"]

    subgraph parsed ["PageContent"]
        Glyphs["glyphs"]
        Paths["paths + shadings"]
        Images["images"]
    end

    subgraph text ["Text"]
        direction TB
        Blocks["group into lines and paragraphs"]
        Installed["installed font covers the text"]
        Embedded["embedded font covers the text"]
        Own["keep font"]
        Substitute["substitute font fallback"]
        Layout["layout text with Core Text"]
    end

    subgraph redact ["Redact"]
        direction TB
        Remove["remove glyphs"]
        Clip["clip paths"]
        Burn["overwrite pixels"]
    end

    subgraph image ["Image"]
        direction TB
        Place["transform image<br/>move + rotate<br/>crop + replace"]
    end

    subgraph scan ["Scan"]
        Flatten["remove distortion<br/>+ straighten"]
        Filter["color filter"]
        OCR["OCR<br/><small>Vision.framework</small>"]
        Layer["invisible text layer"]
    end

    Builder["PageBuilder<br/><small>new content stream</small>"]
    Store["PDFStore"]

    Page --> parsed
    Page -- "rendered page" --> OCR --> Layer
    Blocks --> Installed
    Installed -- true --> Own
    Installed -- false --> Embedded
    Embedded -- true --> Own
    Embedded -- false --> Substitute
    Own & Substitute --> Layout
    Glyphs --> text
    Glyphs & Paths & Images --> redact
    Images --> image
    Images --> Flatten --> Filter
    text & redact & image --> Builder
    Filter & Layer --> Builder
    Builder --> Store

    style Builder stroke:#FF6D00
```

### Saving

Changes are appended to the original bytes by default so existing signatures stay intact. Redaction forces a full rewrite.

```mermaid
flowchart LR
    Store["PDFStore"]

    subgraph prepare ["Forms"]
        direction TB
        XFA["sync XFA datasets"]
        Fields["set NeedAppearances"]
    end

    subgraph writer ["PDFFileWriter"]
        direction TB
        Check["contains redacted + damaged xref"]
        Update["incremental update<br/><small>modified objects</small>"]
        Rewrite["full rewrite<br/><small>reachable objects</small>"]
    end

    subgraph sign ["DigitalSignature"]
        direction TB
        Range["fill in ByteRange"]
        CMS["detached CMS<br/><small>RSA or ECDSA with SHA-256</small>"]
    end

    File[("PDF")]

    XFA --> Fields
    Check -- false --> Update
    Check -- true --> Rewrite
    Range --> CMS
    Store --> prepare --> writer
    writer -- "certificate" --> sign --> File
    writer --> File

    style Update stroke:#FF6D00
```

Check out [`build.sh`](build.sh) for development builds, or the [CI](.github/workflows/build.yml) for building with [`fastlane`](https://github.com/fastlane/fastlane).

## License

[AGPL-3.0-only](LICENSE). Commercial license is available upon request.

Bundling this software into closed-source commercial applications, proprietary products, or App Store distributions without an explicit commercial license is copyright infringement.
