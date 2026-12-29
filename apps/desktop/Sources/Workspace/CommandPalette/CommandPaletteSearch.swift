import Foundation

enum CommandPaletteSearch {
    // Keep menu order within each group. A title match outranks a category or command ID.
    static func matches(_ query: String, in commands: [DesktopCommand]) -> [DesktopCommand] {
        let terms = query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        guard !terms.isEmpty else { return commands }
        let phrase = terms.joined()
        var prefix = [DesktopCommand]()
        var titleMatches = [DesktopCommand]()
        var other = [DesktopCommand]()
        for command in commands {
            let title = command.title.lowercased().filter { !$0.isWhitespace }
            if title.hasPrefix(phrase) {
                prefix.append(command)
            } else if terms.allSatisfy({ title.contains($0) }) {
                titleMatches.append(command)
            } else {
                let details = [title, command.category, command.id, command.shortcutLabel]
                    .joined(separator: " ").lowercased()
                if terms.allSatisfy({ details.contains($0) }) { other.append(command) }
            }
        }
        return prefix + titleMatches + other
    }
}
