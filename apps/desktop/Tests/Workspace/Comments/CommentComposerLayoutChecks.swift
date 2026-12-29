import CoreGraphics

func checkCommentComposerLayout() {
    for width: CGFloat in [156, 164, 180, 232, 279, 314, 334, 372] {
        for local in [false, true] {
            func layout(_ text: CGFloat, hint: CGFloat = 0, choices: Int = 0) -> CommentComposerLayout {
                CommentComposerLayout(width: width, local: local, preview: false,
                                      textWidth: text, hintWidth: hint, choices: choices)
            }
            if width >= 279 { precondition(layout(0).preferredHeight == 44) }
            let draft = CommentComposerLayout(width: width, local: local, preview: true,
                                              textWidth: .greatestFiniteMagnitude, hintWidth: 160, choices: 0)
            precondition(draft.preferredHeight == 44)
            let twoLines = layout(.greatestFiniteMagnitude)
            let expanded = twoLines.frames(height: twoLines.preferredHeight)
            precondition(expanded.input.height >= 44 && expanded.input.maxY <= expanded.send.minY)
            var long = twoLines
            long.wrappedHeight = 120
            let tall = long.frames(height: long.preferredHeight)
            precondition(tall.input.height == 120 && tall.input.maxY <= tall.send.minY)
            for state in [layout(0), layout(135), twoLines, layout(20, hint: 160), layout(100, hint: 30, choices: 1)] {
                for height in [state.preferredHeight, 54] {
                    let frame = state.frames(height: height)
                    let bounds = CGRect(x: 0, y: 0, width: width, height: height)
                    precondition(bounds.contains(frame.input) && bounds.contains(frame.scope) && bounds.contains(frame.send))
                    precondition(frame.input.height >= 24 && !frame.input.intersects(frame.scope))
                    precondition(!frame.input.intersects(frame.send) && !frame.hint.intersects(frame.scope))
                    if !local { precondition(!frame.input.intersects(frame.mention)) }
                    if state.choices > 0 { precondition(frame.input.minY >= 25) }
                }
            }
        }
    }
}
