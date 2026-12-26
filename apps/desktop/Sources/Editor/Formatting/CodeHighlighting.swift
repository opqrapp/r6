import AppKit

// Keep ranges relative to the block. Other rows can move during analysis.
@MainActor
final class CodeHighlighting {
    private final class Block {
        let language: String
        var text: String
        var line: Int
        var analysis: CodeAnalysis?
        var task: Task<Void, Never>?
        var needsFullPaint = true

        init(_ row: Row, language: String, line: Int) {
            self.language = language
            text = row.text
            self.line = line
        }

        deinit { task?.cancel() }
    }

    private var blocks: [UInt64: Block] = [:]
    private var deferred = false

    // A structural edit can replace the backing storage, including its rendering attributes.
    func refresh(in editor: OutlineEditor) {
        if !blocks.isEmpty, let manager = editor.textLayoutManager {
            manager.removeRenderingAttribute(.foregroundColor, for: manager.documentRange)
        }
        deferred = false
        var previous = blocks
        blocks.removeAll(keepingCapacity: true)
        guard editor.outline.rows.hasCode else { return }
        let lines = editor.lines
        let code = lines.direct?.codeIndices() ?? lines.indices.filter { lines[$0].controls.style == .code }
        for index in code {
            let row = editor.outline.rows[lines[index].row]
            guard let language = row.language, !row.text.isEmpty else { continue }
            if let block = previous.removeValue(forKey: row.id), block.language == language {
                block.line = index
                block.needsFullPaint = true
                blocks[row.id] = block
                if block.text.utf8.elementsEqual(row.text.utf8) {
                    if block.task == nil { paint(block, in: editor) }
                } else {
                    schedule(row, block: block, in: editor)
                }
            } else {
                let block = Block(row, language: language, line: index)
                blocks[row.id] = block
                schedule(row, block: block, in: editor)
            }
        }
    }

    func committed(_ line: OutlineEditor.Line, in editor: OutlineEditor) {
        let row = editor.outline.rows[line.row]
        if deferred {
            refresh(in: editor)
            return
        }
        guard let language = row.language else { return }
        guard !row.text.isEmpty else {
            blocks[row.id] = nil
            return
        }
        let block = blocks[row.id] ?? Block(row, language: language, line: editor.line(at: line.start))
        blocks[row.id] = block
        schedule(row, block: block, in: editor)
    }

    private func schedule(_ row: Row, block: Block, in editor: OutlineEditor) {
        if let pending = block.task {
            // TextKit can drop colors even when a cancelled edit's text is restored
            // before analysis. The next diff may skip that line entirely.
            pending.cancel()
            block.needsFullPaint = true
        }
        block.text = row.text
        let previous = block.analysis
        let language = block.language
        block.task = Task { [weak editor, weak block] in
            guard !Task.isCancelled else { return }
            let result = await CodeAnalysis.analyze(row.text, language: language, previous: previous)
            guard let block, let editor, !Task.isCancelled else { return }
            block.task = nil
            block.analysis = result
            editor.highlighting.paint(block, in: editor)
        }
    }

    private func paint(_ block: Block, in editor: OutlineEditor) {
        guard editor.composition.pending == nil, !editor.hasMarkedText() else {
            deferred = true
            return
        }
        let line = editor.lines[block.line]
        guard let manager = editor.textLayoutManager,
              let start = manager.location(manager.documentRange.location, offsetBy: line.start) else { return }
        let affected: ArraySlice<CodeAnalysis.Line>
        let dirty: NSRange
        if let analysis = block.analysis, !block.needsFullPaint, !analysis.changed.isEmpty {
            affected = analysis.lines[analysis.changed]
            dirty = analysis.changedRange
        } else {
            affected = block.analysis?.lines[...] ?? []
            dirty = NSRange(location: 0, length: block.text.utf16.count)
        }
        block.needsFullPaint = false
        var offset = dirty.location
        guard let from = manager.location(start, offsetBy: offset),
              let end = manager.location(from, offsetBy: dirty.length),
              let range = NSTextRange(location: from, end: end) else { return }
        manager.removeRenderingAttribute(.foregroundColor, for: range)
        for part in affected {
            for token in part.tokens {
                guard let a = manager.location(start, offsetBy: offset + token.range.location),
                      let b = manager.location(a, offsetBy: token.range.length),
                      let span = NSTextRange(location: a, end: b) else { continue }
                manager.addRenderingAttribute(.foregroundColor, value: token.color, for: span)
            }
            offset += part.text.utf16.count + 1
        }
        editor.needsDisplay = true
    }
}
