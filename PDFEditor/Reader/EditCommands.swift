import Foundation

@MainActor
enum EditCommands {
    static var nodes: [MenuNode] {
        [
            .command(String(localized: "Paste and Match Style"), DocumentView.pastePlain, key: MenuKey("v", [.command, .option, .shift])),
            .command(String(localized: "Duplicate"), #selector(DocumentView.duplicate(_:)))
        ]
    }
}
