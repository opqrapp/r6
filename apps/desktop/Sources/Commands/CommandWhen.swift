import Foundation

/// Compile once when loading a binding. The context belongs to the current key event.
struct CommandWhen: Equatable {
    static let keys: Set<String> = [
        "editorTextFocus", "editorFocus", "textInputFocus", "inputFocus", "editorHasSelection",
        "editorHasMultipleSelections", "editorReadonly", "sideBarFocus", "sideBarVisible",
        "searchViewletVisible", "searchInputFocus", "panelFocus", "activePanel", "activeViewlet",
        "activeEditor", "editorLangId", "resourceExtname", "workspaceFolderCount", "multipleEditorGroups",
        "activeEditorGroupIndex", "isMac", "isWeb", "hasDocument", "canEdit", "inCodeBlock",
        "hasMultipleTabs", "isPrivateTab"
    ]

    private let condition: Condition

    init(_ text: String) throws {
        var parser = Parser(text)
        condition = try parser.parse()
    }

    func matches(_ context: [String: String]) -> Bool {
        condition.matches(context)
    }

    enum Condition: Equatable {
        case constant(Bool)
        case flag(String)
        case equals(String, String)
        case number(String, Comparison, Double)
        case pattern(String, NSRegularExpression)
        indirect case not(Condition)
        case all([Condition])
        case any([Condition])

        func matches(_ context: [String: String]) -> Bool {
            switch self {
            case .constant(let result):
                return result
            case .flag(let key):
                guard let value = context[key] else { return false }
                return !value.isEmpty && value != "false" && value != "0"
            case let .equals(key, expected):
                return context[key] == expected
            case let .number(key, op, expected):
                guard let text = context[key], let value = Double(text), value.isFinite else { return false }
                switch op {
                case .less: return value < expected
                case .lessOrEqual: return value <= expected
                case .greater: return value > expected
                case .greaterOrEqual: return value >= expected
                }
            case let .pattern(key, regex):
                guard let value = context[key], value.utf8.count <= 512 else { return false }
                let range = NSRange(value.startIndex..., in: value)
                return regex.firstMatch(in: value, range: range) != nil
            case .not(let operand):
                return !operand.matches(context)
            case .all(let terms):
                return terms.allSatisfy { $0.matches(context) }
            case .any(let terms):
                return terms.contains { $0.matches(context) }
            }
        }
    }

    enum Comparison: String, CaseIterable {
        // The parser takes the first match, so longer operators come first.
        case lessOrEqual = "<="
        case greaterOrEqual = ">="
        case less = "<"
        case greater = ">"
    }
}
