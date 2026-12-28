import Foundation

enum Edit: UInt64 {
    case replace = 1, split, firstChild, backspace, indent, outdent, up, down
    case duplicate, deleteRows, newRow, indentRows, outdentRows, upRows, downRows
    case paste, pasteRows, splitChild, groupRows, replaceParagraphs
}

enum BranchPlacement: UInt64 {
    case before = 1, after, firstChild
}

// Raw values are shared with the Blood core and persisted in documents.
enum RowStyle: Int, Codable, Sendable, CaseIterable {
    case normal = 0
    case heading1 = 1, heading2 = 2, heading3 = 3, heading4 = 4, heading5 = 5, heading6 = 6
    case quote = 7, numbered = 8, unchecked = 9, checked = 10, code = 11
}

extension String {
    var isCodeLanguageID: Bool {
        guard (1...32).contains(utf8.count) else { return false }
        for (index, byte) in utf8.enumerated() {
            switch byte {
            case 97...122, 48...57: continue
            case 45, 95: if index == 0 { return false }
            default: return false
            }
        }
        return true
    }

    // Swift treats CRLF as one Character, preserving one soft break per source line.
    var codeLines: String {
        split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).joined(separator: "\u{2028}")
    }

    var plainLines: String { replacingOccurrences(of: "\u{2028}", with: "\n") }
}

struct Row {
    let id: UInt64
    let depth: Int
    var text: String
    var style: RowStyle = .normal
    var language: String?
    var runs: [InlineRun] = []
    var storedText: String { style == .code ? text.plainLines : text }
}
