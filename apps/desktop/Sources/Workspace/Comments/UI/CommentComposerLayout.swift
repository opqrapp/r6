import CoreGraphics
import Foundation

/// Measure against the single-line field, even after moving tools down. Otherwise
/// a wrapped line would fit the wider field and immediately move the tools back.
struct CommentComposerLayout {
    let width: CGFloat
    let local: Bool
    let preview: Bool
    let textWidth: CGFloat
    let hintWidth: CGFloat
    let choices: Int
    var wrappedHeight: CGFloat = 47

    private var sendWidth: CGFloat { width < 180 ? 24 : 30 }
    private var mentionWidth: CGFloat { width < 180 ? 24 : 28 }
    private var trailing: CGFloat { width < 180 ? 2 : 6 }
    private var controls: CGFloat { sendWidth + trailing + (local ? 0 : mentionWidth) }
    private var audience: CGFloat { local ? 51 : 65 }
    private var inlineWidth: CGFloat { max(0, width - controls - audience - 6) }
    private var toolsBelow: Bool { inlineWidth < 94 || textWidth + 24 > inlineWidth || hintWidth > 0 }
    private var candidates: CGFloat { choices == 0 ? 0 : CGFloat(choices) * 26 + 7 }
    var hintHeight: CGFloat { hintWidth > 0 && hintWidth > width - controls - audience - 18 ? 32 : 0 }
    var preferredHeight: CGFloat {
        if preview { return 44 }
        let field: CGFloat = textWidth + 24 > width ? wrappedHeight + 37 : 66
        return (toolsBelow ? field : 44) + candidates + hintHeight
    }

    struct Frames {
        let input: CGRect
        let scope: CGRect
        let mention: CGRect
        let send: CGRect
        let hint: CGRect
    }

    func frames(height: CGFloat) -> Frames {
        let separate = toolsBelow && height >= candidates + hintHeight + 62
        let choiceHeight = min(candidates, max(0, height - 29))
        let shortHint = !separate && choices == 0 && hintWidth > 0 && height >= 54
        let top = shortHint ? 28 : choiceHeight
        let row: CGFloat = shortHint ? 26 : 28
        let y = separate ? height - 33 : max(0, floor((height + top - row) / 2))
        let send = CGRect(x: width - sendWidth - trailing, y: y, width: sendWidth, height: row)
        let mention = CGRect(x: send.minX - mentionWidth, y: y, width: mentionWidth, height: row)
        let scope = CGRect(x: width - controls - audience, y: y + 5, width: audience, height: 18)
        let field = separate
            ? CGRect(x: 1, y: top + 4, width: max(0, width - 2), height: y - top - hintHeight - 4)
            : CGRect(x: 1, y: y, width: inlineWidth, height: row)
        let hint: CGRect
        if shortHint {
            hint = CGRect(x: 6, y: 0, width: max(0, width - 12), height: top)
        } else if separate && hintHeight > 0 {
            hint = CGRect(x: 9, y: y - hintHeight, width: max(0, width - 18), height: hintHeight)
        } else if separate {
            hint = CGRect(x: 9, y: y + 5, width: max(0, scope.minX - 15), height: 18)
        } else {
            hint = .zero
        }
        assert(!separate || field.height >= 24)
        return Frames(input: field, scope: scope, mention: mention, send: send, hint: hint)
    }
}
