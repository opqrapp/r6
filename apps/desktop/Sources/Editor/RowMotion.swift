import AppKit

// A temporary surface for visible rows. The text system already owns the new selection and document.
@MainActor
final class RowMotion {
    enum Change {
        case move
        case drop(UInt64)
        case fold(UInt64, collapse: Bool)
        case focus(UInt64, entering: Bool, offset: CGFloat? = nil)
        case lineBreak(UInt64)
        case hideCompleted(UInt64)

        var dropID: UInt64? {
            if case .drop(let id) = self { return id }
            return nil
        }
    }

    private let surface = CALayer()
    private let change: Change
    private let padding: CGFloat
    private var starts: [UInt64: CGPoint] = [:]
    private var sprites: [UInt64: CALayer] = [:]
    private var focus: FocusMotion?
    private var completed: CompletionMotion?
    var blocksFocusClick: Bool { focus?.blocksClick == true }
    private var caretStart: CGPoint?
    private var aboveBreak: UInt64?
    private weak var caret: CALayer?
    private var caretZ: CGFloat = 0
    private let duration: CFTimeInterval
    private var timing = CAMediaTimingFunction(controlPoints: 0.22, 0.62, 0.29, 1)
    private var begin: CFTimeInterval = 0

    init?(editor: OutlineEditor, change: Change, previous: RowMotion?) {
        guard editor.window?.isVisible == true, let host = editor.layer, !editor.hasMarkedText(),
              editor.isOutlineMode || editor.selectedRange().length == 0,
              editor.motionEnabled else { return nil }
        self.change = change
        if case .lineBreak = change {
            padding = editor.paragraphFonts.bodyRowHeight
            duration = previous == nil ? 0.155 : 0.105
            if let layer = editor.insertionLayer {
                caretStart = layer.presentation()?.position ?? layer.position
            }
        } else if case .hideCompleted = change {
            guard editor.isOutlineMode || editor.selectedRanges.count == 1 else { return nil }
            padding = 0
            duration = 0.150
        } else if case .focus = change {
            padding = 0
            duration = previous == nil ? 0.330 : 0.135
            if previous == nil { timing = CAMediaTimingFunction(controlPoints: 0.30, 0.42, 0.12, 1) }
        } else {
            padding = 0
            duration = previous == nil ? 0.19 : 0.135
        }
        let rows = editor.visibleRows(padding: padding)
        guard !rows.isEmpty else { return nil }
        let viewport = editor.visibleRect
        surface.frame = viewport
        surface.bounds = viewport
        surface.zPosition = 10
        surface.masksToBounds = true
        surface.backgroundColor = editor.backgroundColor.cgColor
        surface.name = "r6.rows"
        for row in rows {
            let original = CGPoint(x: row.first.minX, y: row.top)
            if let previous, let delta = previous.displacement(of: row.id) {
                starts[row.id] = CGPoint(x: original.x + delta.x, y: original.y + delta.y)
            } else {
                starts[row.id] = original
            }
        }
        if case let .hideCompleted(id) = change {
            guard let branch = CompletionMotion(id: id, rows: rows, viewport: viewport,
                                                scale: host.contentsScale) else { return nil }
            completed = branch
        }
        if case let .focus(id, entering, _) = change {
            guard let transition = FocusMotion(id: id, entering: entering, rows: rows,
                                               viewport: viewport, scale: host.contentsScale,
                                               previous: previous?.focus) else { return nil }
            focus = transition
        }
        // A quick reversal can bring back children that are still sliding out of sight.
        if let previous, case .fold(_, false) = change {
            for (id, sprite) in previous.sprites where starts[id] == nil {
                if let y = sprite.presentation()?.frame.minY, let old = previous.starts[id] {
                    starts[id] = CGPoint(x: old.x, y: y)
                }
            }
        }
        if case let .fold(id, true) = change {
            for child in children(of: id, in: rows) {
                sprites[child.id] = child.snapshot(in: viewport, scale: host.contentsScale)
            }
        }
        if case let .lineBreak(id) = change, let removed = rows.firstIndex(where: { $0.id == id }) {
            let row = rows[removed]
            if row.first.width == 0 {
                sprites[id] = row.snapshot(in: viewport, scale: host.contentsScale)
                if removed > 0 { aboveBreak = rows[removed - 1].id }
            } else if removed > 0, rows[removed - 1].first.width == 0 {
                // Joining onto an empty row transfers the text to its predecessor's ID.
                starts[rows[removed - 1].id] = starts[id]
            }
        }
    }

    func completionHit(at point: CGPoint) -> CompletionHit? {
        completed?.hit(at: point, sprites: sprites)
    }

    private func displacement(of id: UInt64) -> CGPoint? {
        guard let layer = sprites[id] else { return nil }
        if let visible = layer.presentation(), let root = surface.presentation() {
            let position = visible.convert(visible.bounds.origin, to: root)
            return CGPoint(x: position.x - layer.frame.minX, y: position.y - layer.frame.minY)
        }
        // Two commands may arrive before Core Animation presents the first frame.
        return focus?.offsets[id]
    }

    private func children(of id: UInt64, in rows: [RowLayout]) -> ArraySlice<RowLayout> {
        guard let i = rows.firstIndex(where: { $0.id == id }) else { return [] }
        return rows[(i + 1)...].prefix { $0.depth > rows[i].depth }
    }

    func play(in editor: OutlineEditor, selection: UInt64, completion: @escaping @MainActor () -> Void) -> Bool {
        guard let host = editor.layer else { return false }
        let viewport = editor.visibleRect
        if let focus {
            guard focus.id == selection,
                  focus.prepare(rows: editor.visibleRows(), viewport: viewport, starts: starts,
                                surface: surface, scale: host.contentsScale),
                  let offset = focus.offsets[selection] else { return false }
            sprites = focus.sprites
            start(in: host, completion: completion)
            focus.animate(using: self)
            finish(in: editor, offset: offset)
            return true
        }
        let scroll = viewport.minY - surface.bounds.minY
        if surface.bounds != viewport {
            guard case .lineBreak = change else { return false }
            // Return at the window edge can scroll the document before the first frame.
            starts = starts.mapValues { CGPoint(x: $0.x, y: $0.y + scroll) }
            caretStart?.y += scroll
            surface.frame = viewport
            surface.bounds = viewport
        }
        let rows = editor.visibleRows(padding: padding)
        guard !rows.isEmpty else { return false }
        let reveal = CALayer()
        reveal.masksToBounds = true
        var height: CGFloat = 0
        var revealOffset: CGFloat = 0
        var incoming: Set<UInt64> = []
        var boundary = CGFloat.infinity
        if let completed {
            guard !editor.completionScopeIsEmpty, editor.visibleIndex(ofID: completed.id) == nil else { return false }
            boundary = completed.top
            height = completed.height
            completed.prepare(in: surface, start: starts[completed.id])
        } else if case let .fold(id, collapse) = change, let parent = rows.first(where: { $0.id == id }) {
            boundary = parent.bottom
            let children = children(of: id, in: rows)
            incoming = Set(children.map(\.id))
            let end = collapse ? sprites.values.map(\.frame.maxY).max() : children.last?.bottom
            height = min(surface.bounds.height, max(0, (end ?? boundary) - boundary))
        } else if case let .lineBreak(id) = change {
            if let index = rows.firstIndex(where: { $0.id == id }) {
                if index > 0 { aboveBreak = rows[index - 1].id }
                boundary = rows[index].top
                incoming.insert(id)
                height = rows[index].bottom - boundary
            }
            // The edge revealing a bullet follows the row above, including on key repeat.
            if let aboveBreak, let start = starts[aboveBreak], let above = rows.first(where: { $0.id == aboveBreak }) {
                revealOffset = start.y - above.top
            }
            if let removed = sprites[id] {
                removed.position.y += scroll - revealOffset
                boundary = removed.frame.minY
                height = removed.frame.height
            }
        }
        if boundary.isFinite, completed == nil {
            let clip = CGRect(x: surface.bounds.minX, y: boundary, width: surface.bounds.width,
                              height: max(0, surface.bounds.maxY - boundary))
            reveal.frame = clip
            reveal.bounds = clip
            surface.addSublayer(reveal)
        }
        var offsets: [UInt64: CGPoint] = [:]
        let moving = change.dropID ?? selection
        let branch = Set(children(of: moving, in: rows).map(\.id))
        let capture = viewport.insetBy(dx: 0, dy: -padding)
        let selected = editor.isOutlineMode ? editor.selectedLineGroups : []
        for row in rows where row.bottom > capture.minY && row.top < capture.maxY {
            let highlighted = selected.contains { $0.contains(row.index) }
            guard let sprite = row.snapshot(in: capture, scale: host.contentsScale,
                                            highlight: highlighted ? editor : nil) else { return false }
            sprites[row.id] = sprite
            let offset: CGPoint
            if let start = starts[row.id] {
                offset = CGPoint(x: start.x - row.first.minX, y: start.y - row.top)
            } else if row.top >= boundary {
                offset = CGPoint(x: 0, y: incoming.contains(row.id) ? -height : height)
            } else {
                offset = .zero
            }
            offsets[row.id] = offset
            completed?.track(row, offset: offset)
            if row.id == moving || branch.contains(row.id) { sprite.zPosition = 1 }
            switch change {
            case .move, .drop, .hideCompleted: sprite.backgroundColor = surface.backgroundColor
            default: break
            }
            (incoming.contains(row.id) ? reveal : surface).addSublayer(sprite)
        }
        start(in: host, completion: completion)
        if let completed {
            completed.fade(at: begin)
            begin += 0.040
            animate(completed.layer, key: "r6.collapse", path: "bounds.size.height", from: height, to: 0)
        }
        slide(reveal, from: CGPoint(x: 0, y: revealOffset))
        for (id, sprite) in sprites {
            if let offset = offsets[id] {
                slide(sprite, from: offset)
            } else {
                // Clip disappearing rows as they slide under the line above.
                reveal.addSublayer(sprite)
                let y = starts[id]?.y ?? sprite.frame.minY
                sprite.position.y -= height
                slide(sprite, from: CGPoint(x: 0, y: y - sprite.frame.minY - revealOffset))
            }
        }
        finish(in: editor, offset: offsets[selection])
        return true
    }

    private func start(in host: CALayer, completion: @escaping @MainActor () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // Clean up on the actual last frame, including when the render server starts late.
        CATransaction.setCompletionBlock { DispatchQueue.main.async(execute: completion) }
        host.addSublayer(surface)
        begin = CACurrentMediaTime()
    }

    private func finish(in editor: OutlineEditor, offset: CGPoint?) {
        if let layer = editor.insertionLayer, let offset {
            caret = layer
            caretZ = layer.zPosition
            layer.zPosition = surface.zPosition + 1
            let delta = caretStart.map { CGPoint(x: $0.x - layer.position.x, y: $0.y - layer.position.y) }
            slide(layer, from: delta ?? offset)
        }
        CATransaction.commit()
    }

    func slide(_ layer: CALayer, from offset: CGPoint) {
        guard offset != .zero else { return }
        animate(layer, key: "r6.branch", path: "position", from: offset, to: CGPoint.zero)
    }

    func animate(_ layer: CALayer, key: String, path: String, from: Any, to: Any) {
        let animation = CABasicAnimation(keyPath: path)
        animation.isAdditive = path == "position"
        animation.beginTime = layer.convertTime(begin, from: nil)
        animation.fillMode = .backwards
        animation.fromValue = from
        animation.toValue = to
        animation.duration = duration
        animation.timingFunction = timing
        layer.add(animation, forKey: key)
    }

    func stop() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        surface.removeFromSuperlayer()
        caret?.removeAnimation(forKey: "r6.branch")
        caret?.zPosition = caretZ
        CATransaction.commit()
    }
}

private extension OutlineEditor {
    var insertionLayer: CALayer? {
        guard !isOutlineMode else { return nil }
        return subviews.first { $0 is NSTextInsertionIndicator && !$0.isHidden }?.layer
    }
}
