import AppKit

/// Preserve the input's first responder, marked text and undo manager when new
/// replies arrive. Only the surrounding message views are replaced.
final class CommentStack: NSStackView {
    override var isFlipped: Bool { true }
    let reply = NSView()
    private lazy var height = reply.heightAnchor.constraint(equalToConstant: 0)
    var hasReply: Bool { reply.superview != nil }

    typealias Position = DiscussionReading.Position
    private(set) var reading: DiscussionReading?
    private var pending: Position?
    private var saveTask: Task<Void, Never>?
    private var initialLayout = false

    func begin(workspace: String, document: String, panel: CommentPanel) -> DiscussionReading {
        if let reading, reading.workspace == workspace && reading.document == document { return reading }
        let state = DiscussionReading(workspace: workspace, document: document)
        reading = state
        if pending == nil { pending = state.position }
        panel.showsResolved = state.position?.resolved ?? false
        initialLayout = true
        return state
    }

    private func position(_ panel: CommentPanel) -> Position {
        let top = max(0, panel.readingPosition)
        if top > 0 {
            for row in arrangedSubviews {
                guard let id = row.identifier else { continue }
                let rect = convert(row.bounds, from: row)
                if rect.maxY > top {
                    return Position(id: id.rawValue, distance: rect.minY - top,
                                    fallback: top, resolved: panel.showsResolved)
                }
            }
        }
        return Position(id: nil, distance: 0, fallback: top, resolved: panel.showsResolved)
    }

    func scheduleSave(_ panel: CommentPanel) {
        guard reading != nil, !initialLayout else { return }
        saveTask?.cancel()
        saveTask = Task { [weak self, weak panel] in
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            guard let self, let panel else { return }
            reading?.position = position(panel)
        }
    }

    func end(_ panel: CommentPanel) {
        saveTask?.cancel()
        if !initialLayout { reading?.position = position(panel) }
        reading = nil
        pending = nil
        initialLayout = false
    }

    func transfer(_ panel: CommentPanel) {
        guard !panel.atEnd, panel.readingPosition > 0 else { return }
        let place = position(panel)
        if let id = place.id, id.hasPrefix("comment-") {
            panel.pages.transferred = String(id.dropFirst("comment-".count))
            pending = place
        }
    }

    func readingMark(_ panel: CommentPanel) -> Position? {
        defer { pending = nil; initialLayout = false }
        if let pending { return pending }
        if initialLayout { return Position(id: nil, distance: 0, fallback: 0) }
        if panel.isPopup || panel.readingPosition <= 0 { return nil }
        return position(panel)
    }

    func offset(for mark: Position?) -> CGFloat? {
        guard let mark else { return nil }
        guard let id = mark.id, let row = arrangedSubviews.first(where: { $0.identifier?.rawValue == id })
        else { return mark.fallback }
        return convert(row.bounds, from: row).minY - mark.distance
    }

    func expand(_ thread: String, shown: Int, total: Int, first: String, panel: CommentPanel) {
        guard let reading, shown < total,
              let button = arrangedSubviews.first(where: { $0.identifier?.rawValue == "more-" + thread }),
              let clip = enclosingScrollView?.contentView else { return }
        // Start the new batch at the button, moving up only if it would land below the fold.
        let top = panel.readingPosition
        let distance = min(convert(button.bounds, from: button).minY - top, max(0, clip.bounds.height - 76))
        pending = Position(id: "comment-" + first, distance: distance, fallback: top)
        reading.showMore(thread, shown: shown, total: total)
        let focused = window?.firstResponder === button
        panel.onShowMore?()
        if panel.atEnd { panel.onRead?() }
        if focused {
            let next = arrangedSubviews.first { $0.identifier?.rawValue == "more-" + thread }
            window?.makeFirstResponder(next ?? panel)
        }
        scheduleSave(panel)
    }

    func replace(with rows: [NSView]) {
        let keep = rows.contains { $0 === reply }
        for old in arrangedSubviews where old !== reply || !keep {
            old.removeFromSuperview()
        }
        for (i, row) in rows.enumerated() {
            if row === reply && hasReply { continue }
            insertArrangedSubview(row, at: i)
            row.widthAnchor.constraint(equalTo: widthAnchor, constant: -edgeInsets.left * 2).isActive = true
        }
        assert(arrangedSubviews.count == rows.count)
    }

    func place(_ composer: CommentComposer, in panel: NSView, inline: Bool) {
        let parent = inline ? reply : panel
        if composer.superview !== parent {
            let typing = composer.window?.firstResponder === composer.input
            parent.addSubview(composer)
            if typing { panel.window?.makeFirstResponder(composer.input) }
        }
        if hasReply {
            let width = max(0, panel.bounds.width - edgeInsets.left - edgeInsets.right)
            let size = inline ? composer.preferredHeight(for: width) : 0
            if height.constant != size { height.constant = size }
            if !height.isActive { height.isActive = true }
        }
        guard inline else { return }
        composer.autoresizingMask = [.width, .height]
        composer.frame = reply.bounds
    }
}
