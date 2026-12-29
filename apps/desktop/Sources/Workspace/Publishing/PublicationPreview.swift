import AppKit

extension PublicationPopover: NSTextViewDelegate {
    // Bound TextKit layout work even when the outline contains 250,000 rows.
    func drawPreview(_ review: PublicationReview, changesOnly: Bool) {
        let count = changesOnly ? review.changes.count : review.current.rows.count
        let start = min(count, previewStart)
        let end = min(count, start + 64) // Snapshot validation bounds start to maxRows.
        let text = NSTextView()
        text.isEditable = false
        text.delegate = self
        let scroll = agentTextBox(text, label: changesOnly ? "게시할 변경 내용" : "문서 전체", height: 250)
        text.isRichText = true
        text.isSelectable = true
        text.textContainerInset = NSSize(width: 6, height: 8)
        card.add(scroll, height: 250)
        let body = NSMutableAttributedString()
        if changesOnly, let old = review.posted, old.title != review.current.title {
            body.line("제목 변경  \(old.title) → \(review.current.title)\n", color: .labelColor)
        }
        for index in start..<end {
            let item = changesOnly ? review.changes[index] : .init(old: nil, new: index)
            if let before = item.old, let posted = review.posted {
                body.row(before, in: posted, prefix: item.new == nil ? "삭제" : "이전", original: false)
            }
            if let after = item.new {
                let hidden = editor?.completionScopeIsEmpty == true || editor?.lines.index(ofRow: after) == nil
                var tag = changesOnly ? (item.old == nil ? "추가" : "변경") : ""
                if hidden { tag += tag.isEmpty ? "숨김" : " · 숨김" }
                body.row(after, in: review.current, prefix: tag, original: true)
            }
        }
        text.textStorage?.setAttributedString(body)
        text.scrollToBeginningOfDocument(nil)
        if count > 64 {
            let previous = button("이전", #selector(previousRows))
            let next = button("다음", #selector(nextRows))
            previous.isEnabled = start > 0
            next.isEnabled = end < count
            card.note("\(start + 1)–\(end) / \(count)")
            card.actions(previous, next)
        }
    }

    @objc private func nextRows() {
        guard let review, previewStart < max(review.current.rows.count, review.changes.count) else { return }
        previewStart += 64
        render()
    }

    @objc private func previousRows() {
        guard previewStart >= 64 else { return }
        previewStart -= 64
        render()
    }

    func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
        guard let owner = anchor?.activeOwner(for: target.key), let review,
              let hash = link as? String ?? (link as? URL)?.absoluteString,
              review.current.files[hash] != nil else { return true }
        do {
            let store = owner.editingStore
            let id = try store.db.one("SELECT id FROM assets WHERE hash=?", [hash]) { try $0.string(0) }
            guard var part = review.current.rows.lazy.flatMap(\.content).first(where: { $0.assetID == hash }) else {
                return true
            }
            part.assetID = id
            part.fileID = nil
            inspecting = true
            defer { inspecting = false }
            owner.openAttachment(part)
        } catch {
            showError("이 Mac에서 첨부 원본을 찾지 못했습니다. 동기화 후 다시 시도하세요.")
        }
        return true
    }
}

private extension NSMutableAttributedString {
    @MainActor
    func line(_ value: String, color: NSColor, link: String? = nil) {
        var attributes: [NSAttributedString.Key: Any] = [.foregroundColor: color, .font: NSFont.r6Font(ofSize: 13)]
        if let link { attributes[.link] = link }
        append(NSAttributedString(string: value, attributes: attributes))
    }

    @MainActor
    func row(_ index: Int, in snapshot: PublicationSnapshot, prefix: String, original: Bool) {
        let row = snapshot.rows[index]
        let color = original ? NSColor.labelColor : NSColor.secondaryLabelColor
        if !prefix.isEmpty { line("[\(prefix)] ", color: .controlAccentColor) }
        let indent = String(repeating: "　", count: min(row.depth, 8))
        let style = row.content.first?.style
        let mark = style == .unchecked ? "☐" : style == .checked ? "☑" : "•"
        line("\(index + 1)  \(indent)\(mark)  ", color: .secondaryLabelColor)
        for part in row.content {
            switch part.type {
            case .text:
                line(part.text ?? "", color: color)
                if let href = part.href { line(" (\(href))", color: .secondaryLabelColor) }
            case .link:
                line("[비공개 링크]", color: .secondaryLabelColor)
            case .style:
                break
            case .image, .audio, .file:
                guard let id = part.assetID, let file = snapshot.files[id] else { continue }
                let size = ByteCountFormatter.string(fromByteCount: file.size, countStyle: .file)
                let name = part.name ?? "첨부"
                let caption = part.caption.map { " · \($0)" } ?? ""
                line("[\(name)\(caption) · \(size)]", color: color, link: original ? id : nil)
            }
        }
        line("\n", color: color)
    }
}
