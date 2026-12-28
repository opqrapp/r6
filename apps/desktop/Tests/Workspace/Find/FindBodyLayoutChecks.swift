import AppKit

@MainActor
func checkFindBodyLayout() {
    let body = FindPanelBody()
    let document = FindDocumentID(workspaceID: "팀", documentID: "문서")
    var history = FindHistory()
    let longQuery = String(repeating: "길게 작성한\n검색어", count: 5)
    history.toggle(FindSearch(query: longQuery, options: FindOptions(matchCase: true, wholeWord: true, regex: true),
                              scope: .current(document), targetType: .attachment))
    history.record(FindSearch(query: "메모"))
    history.record(FindSearch(query: "메모", options: FindOptions(matchCase: true)))
    history.record(FindSearch(query: "메모", scope: .current(document), targetType: .comment))

    let targets: [FindItem.Target] = [.row(id: "1", offset: 0), .comment(thread: "2", message: "3"),
                                     .attachment(row: "4", offset: 0, caption: false)]
    let hits = targets.map { target in
        let id = FindItem.ID(workspaceID: "팀", documentID: "문서", target: target)
        let text = "여러 글자를 담은 긴 문맥 👩‍💻 검색 결과"
        let item = FindItem(id: id, path: "팀 › 회의록", text: text, parentTitle: "맥")
        return FindHit(item: item, occurrence: 0, ranges: [(text as NSString).range(of: "검색")])
    }

    for width in [SidebarColumn.minimumWidth, CGFloat(214), CGFloat(320)] {
        body.setFrameSize(NSSize(width: width, height: 220))
        body.show(history: history)
        body.status("", failed: false, action: nil)
        body.layoutSubtreeIfNeeded()
        checkHistoryRows(body.history)

        body.showResults()
        body.list.show(hits, keeping: hits[0].id)
        body.layoutSubtreeIfNeeded()
        let list = body.list
        for row in hits.indices {
            let cell = list.tableView(list, viewFor: list.tableColumns[0], row: row)!
            let labels = checkFindRowFrame(cell, in: list, row: row)
            precondition(labels.count == 2 && labels[0].stringValue.contains("검색"))
        }

        body.setFrameSize(NSSize(width: width, height: 44))
        let warning = "일부 내용을 불러오지 못했습니다. 확인된 결과만 표시합니다."
        body.status(warning, failed: true, action: nil)
        body.layoutSubtreeIfNeeded()
        precondition(body.scroll.frame.height >= list.rowHeight)
        body.list.show([], keeping: nil)
        body.status(warning, failed: true, action: .unfiltered)
        body.layoutSubtreeIfNeeded()
        let message = body.message.frame
        let button = body.recovery.frame
        precondition(message.minX == FindLayout.inset && button.minX == message.minX)
        precondition(message.height > 0 && message.maxY <= button.minY && button.height == FindLayout.button)
        precondition(button.maxY <= body.bounds.maxY && body.scroll.frame.minY >= button.maxY)
    }
}

@MainActor
private func checkHistoryRows(_ table: FindHistoryList) {
    precondition(table.numberOfRows == 6 && table.rowHeight == 27)
    var conditions = Set<String>()
    var headings = [String]()
    for row in 0..<table.numberOfRows {
        let cell = table.tableView(table, viewFor: table.tableColumns[0], row: row)!
        let fields = checkFindRowFrame(cell, in: table, row: row)
        let title = fields[0]
        precondition(title.alignment == .left && !title.stringValue.contains("\n"))
        guard let icon = cell.subviews.first(where: { $0 is NSImageView }) as? NSImageView else {
            precondition(fields.count == 1 && title.frame.minX == 0)
            headings.append(title.stringValue)
            continue
        }
        precondition(icon.imageAlignment == .alignLeft)
        if title.stringValue == "메모" {
            if fields.count == 2 { precondition(fields[1].frame.width >= fields[1].intrinsicContentSize.width) }
            conditions.insert(fields.dropFirst().first?.stringValue ?? "")
        } else {
            precondition(title.stringValue.contains("↵") && fields.count == 2)
            precondition(title.frame.width > fields[1].frame.width)
            precondition(cell.toolTip?.contains("정규식") == true)
        }
    }
    precondition(headings == ["고정한 검색", "최근 검색"])
    precondition(conditions.count == 3 && conditions.contains("") && conditions.contains("Aa"))
    precondition(conditions.contains { $0.contains("문서") && $0.contains("댓글") })
}

@MainActor
private func checkFindRowFrame(_ cell: NSView, in table: FindTable, row: Int) -> [NSTextField] {
    let frame = table.frameOfCell(atColumn: 0, row: row)
    let icon = cell.subviews.first(where: { $0 is NSImageView })
    let textInset: CGFloat = icon == nil ? 2 : 0
    precondition(frame.minX + textInset == FindLayout.inset && frame.maxX == table.bounds.width - FindLayout.inset)
    cell.setFrameSize(NSSize(width: frame.width, height: table.rowHeight))
    cell.layoutSubtreeIfNeeded()
    let fields = cell.subviews.compactMap { $0 as? NSTextField }.sorted { $0.frame.minX < $1.frame.minX }
    precondition((1...2).contains(fields.count))
    precondition(fields.allSatisfy { cell.bounds.contains($0.frame) && $0.maximumNumberOfLines == 1 })
    if let image = icon {
        precondition(image.frame.minX == 0 && image.frame.width == FindLayout.icon)
        precondition(fields[0].frame.minX == image.frame.maxX + FindLayout.gap)
        precondition(abs(image.frame.midY - cell.bounds.midY) <= 0.5)
    }
    if fields.count == 2 {
        precondition(fields[0].frame.maxX + FindLayout.gap <= fields[1].frame.minX)
        precondition(fields[1].frame.maxX == cell.bounds.maxX)
        let baselines = fields.map { $0.frame.minY + $0.firstBaselineOffsetFromTop }
        precondition(abs(baselines[0] - baselines[1]) <= 1)
    }
    return fields
}
