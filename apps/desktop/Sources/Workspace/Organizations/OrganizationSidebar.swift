import AppKit

/// Only the selected membership in this window can own a roster or an in-flight read.
final class OrganizationSidebar: NSView {
    weak var panel: NavigationSidebar?
    private weak var source: WorkspaceLibrary?
    private(set) var groups: [AccountOrganization] = []
    private(set) var selected: AccountOrganization?
    private(set) var members: [OrganizationMember] = []
    private(set) var reading: Task<Void, Never>?
    private var offline = false
    private var saving = false
    private enum RosterPosition {
        case bottom
        case member(id: String, row: Int, offset: CGFloat)
    }
    private var pendingPosition: RosterPosition?

    private let title = NSTextField(labelWithString: "조직 관리")
    private let progress = NSProgressIndicator()
    let create = WorkspaceButton()
    let refresh = WorkspaceButton()
    let directory = NSTableView()
    let roster = NSTableView()
    private let groupScroll = NSScrollView()
    private let peopleScroll = NSScrollView()
    private let separator = NSBox()
    let spaces = WorkspaceButton()
    let newSpace = WorkspaceButton()
    private let heading = NSTextField(labelWithString: "멤버")
    let add = WorkspaceButton()
    let exit = WorkspaceButton()
    let notice = NSTextField(wrappingLabelWithString: "")

    var personal: Bool { selected?.id == source?.profile.personalOrganizationID }
    var selectedTitle: String {
        guard let selected, let source else { return "" }
        return source.profile.organizationTitle(selected)
    }
    var canManage: Bool { selected?.role == "admin" && !personal }
    var canChange: Bool { !offline && !saving && !members.isEmpty && reading == nil }
    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        setAccessibilityLabel("조직 관리")
        title.font = .systemFont(ofSize: 14, weight: .semibold)
        heading.font = .systemFont(ofSize: 12, weight: .semibold)
        heading.textColor = .secondaryLabelColor
        notice.font = .systemFont(ofSize: 12)
        notice.maximumNumberOfLines = 4
        separator.boxType = .separator
        progress.style = .spinning
        progress.controlSize = .small
        progress.isDisplayedWhenStopped = false
        for view in [title, heading, notice, separator, progress] { addSubview(view) }

        func button(_ button: NSButton, _ symbol: String, _ text: String, _ help: String, _ action: Selector) {
            button.isBordered = false
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            button.imagePosition = text.isEmpty ? .imageOnly : .imageLeading
            button.font = .systemFont(ofSize: 12, weight: .medium)
            button.title = text
            button.toolTip = help
            button.setAccessibilityLabel(help)
            button.target = self
            button.action = action
            addSubview(button)
        }
        button(refresh, "arrow.clockwise", "", "조직과 멤버 새로 고침", #selector(refreshAll))
        button(create, "plus", "새 조직", "새 조직 만들기", #selector(createGroup))
        button(spaces, "folder", "워크스페이스", "탐색기에서 보기", #selector(showSpaces))
        spaces.alignment = .left
        button(newSpace, "plus", "", "새 워크스페이스 만들기", #selector(createSpace))
        button(add, "person.badge.plus", "추가", "멤버 추가", #selector(addPerson))
        button(exit, "trash", "조직 삭제…", "조직 삭제", #selector(confirmExit))
        exit.alignment = .left
        exit.contentTintColor = .systemRed
        for control in [create, spaces, newSpace, add] { control.contentTintColor = .controlAccentColor }
        install(directory, in: groupScroll, name: "내 조직", height: 30)
        install(roster, in: peopleScroll, name: "조직 멤버", height: 46)
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        let w = bounds.width
        let h = bounds.height
        let width = max(0, w - 28)
        title.frame = NSRect(x: 14, y: 12, width: max(0, w - 114), height: 21)
        create.frame = NSRect(x: w - 74, y: 8, width: 64, height: 28)
        refresh.frame = NSRect(x: w - 101, y: 9, width: 26, height: 26)
        progress.frame = refresh.frame.insetBy(dx: 5, dy: 5)
        let rows = min(CGFloat(groups.count), max(2, floor(h / 120)))
        let inset = groups.isEmpty ? 0 : directory.rect(ofRow: 0).minY
        let height = rows * directory.rowHeight + 2 * inset
        let row = directory.selectedRow
        // Keep the active organization in sight without undoing a user's scroll to another group.
        let keepVisible = height < groupScroll.frame.height && groups.indices.contains(row)
            && directory.visibleRect.intersects(directory.rect(ofRow: row))
        groupScroll.frame = NSRect(x: 0, y: 38, width: w, height: height)
        directory.sizeLastColumnToFit()
        if keepVisible { directory.scrollRowToVisible(row) }
        separator.frame = NSRect(x: 14, y: groupScroll.frame.maxY + 5, width: width, height: 1)
        let spaceWidth = newSpace.isHidden ? width : max(0, width - 29)
        spaces.frame = NSRect(x: 14, y: separator.frame.maxY + 7, width: spaceWidth, height: 26)
        newSpace.frame = NSRect(x: w - 36, y: spaces.frame.minY, width: 26, height: 26)
        heading.frame = NSRect(x: 15, y: spaces.frame.maxY + 11, width: max(0, w - 90), height: 18)
        add.frame = NSRect(x: w - 70, y: heading.frame.midY - 13, width: 60, height: 26)
        exit.frame = NSRect(x: 14, y: h - 40, width: width, height: 28)
        let top = heading.frame.maxY + 5
        let bottom = exit.isHidden ? h - 12 : exit.frame.minY - 5
        let messageHeight = notice.isHidden ? 0 : min(72, max(0, bottom - top))
        let listHeight = max(0, min(bottom - top - messageHeight, CGFloat(members.count) * roster.rowHeight))
        peopleScroll.frame = NSRect(x: 0, y: top, width: w, height: listHeight)
        roster.sizeLastColumnToFit()
        restoreRosterPosition()
        notice.frame = NSRect(x: 15, y: peopleScroll.frame.maxY + 4, width: width, height: messageHeight)
    }

    // A reload clears the roster while checking access. Keep only its position, even across repeated refreshes.
    private func rememberRosterPosition() {
        guard pendingPosition == nil, let last = members.indices.last else { return }
        let visible = roster.visibleRect
        let row = roster.rows(in: visible).location
        guard visible.minY > 0, members.indices.contains(row) else { return }
        if visible.maxY >= roster.rect(ofRow: last).maxY {
            pendingPosition = .bottom
        } else {
            let offset = visible.minY - roster.rect(ofRow: row).minY
            pendingPosition = .member(id: members[row].userID, row: row, offset: offset)
        }
    }

    private func restoreRosterPosition() {
        guard let position = pendingPosition, let last = members.indices.last, peopleScroll.frame.height > 0 else { return }
        pendingPosition = nil
        switch position {
        case .bottom:
            roster.scrollRowToVisible(last)
        case let .member(id, row, offset):
            let index = members.firstIndex { $0.userID == id } ?? min(row, last)
            roster.scroll(NSPoint(x: 0, y: roster.rect(ofRow: index).minY + offset))
        }
    }

    func clear() {
        reading?.cancel()
        reading = nil
        pendingPosition = nil
        source = nil
        groups = []
        selected = nil
        members = []
        directory.reloadData()
        roster.reloadData()
        notice.stringValue = ""
        notice.toolTip = nil
    }

    func configure(reload: Bool = false) {
        guard let panel, panel.controller?.visiblePanel == .organizations,
              let library = panel.explorerLibrary else { return }
        let profile = library.profile
        let list = profile.organizations.filter { $0.role == "admin" || $0.role == "member" }
        let group = list.first { $0.id == panel.organizationID }
            ?? list.first { $0.id == profile.personalOrganizationID } ?? list.first
        let changed = source !== library || selected != group || offline != library.offline
        source = library
        selected = group
        offline = library.offline
        if list != groups {
            groups = list
            directory.reloadData()
        }
        if let row = groups.firstIndex(where: { $0.id == group?.id }), directory.selectedRow != row {
            directory.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            directory.scrollRowToVisible(row)
        }
        let count = library.choices.lazy.filter { $0.organizationID == group?.id }.count
        spaces.title = "워크스페이스 \(count)개  ›"
        spaces.setAccessibilityLabel("\(selectedTitle) 워크스페이스 \(count)개, 탐색기에서 보기")
        guard changed || reload else { updateControls(); return }
        if changed { pendingPosition = nil } else { rememberRosterPosition() }
        readMembers()
    }

    private func readMembers() {
        reading?.cancel()
        reading = nil
        members = []
        guard let library = source, let group = selected, !offline else {
            display(offline ? "오프라인입니다. 연결 후 새로 고침을 눌러 주세요." : "소속된 조직이 없습니다.")
            return
        }
        reading = Task { [weak self] in
            do {
                let members = try await library.api.organizationMembers(group.id)
                try Task.checkCancellation()
                self?.show(members, in: group.id, library: library)
            } catch {
                guard !Task.isCancelled, let self, source === library, selected == group else { return }
                reading = nil
                display(error.localizedDescription, error: true)
            }
        }
        display("멤버를 불러오는 중…")
    }

    func show(_ people: [OrganizationMember], in id: String, library: WorkspaceLibrary) {
        guard source === library, selected?.id == id, !offline else { return }
        reading?.cancel()
        reading = nil
        guard people.contains(where: { $0.userID == library.api.userID && $0.role == selected?.role }) else {
            members = []
            display("조직 권한이 바뀌었습니다. 새로 고침을 눌러 주세요.", error: true)
            return
        }
        rememberRosterPosition()
        members = people
        display(personal ? "개인 조직은 나만 사용합니다. 함께 작업하려면 새 조직을 만드세요." : "")
    }

    func setSaving(_ value: Bool) {
        saving = value
        refresh.isHidden = saving
        if saving { progress.startAnimation(nil) } else { progress.stopAnimation(nil) }
        roster.reloadData()
        updateControls()
    }

    private func display(_ message: String, error: Bool = false) {
        if error { pendingPosition = nil }
        notice.stringValue = message
        notice.toolTip = message
        notice.isHidden = message.isEmpty
        notice.textColor = error ? .systemRed : .secondaryLabelColor
        heading.stringValue = members.isEmpty ? "멤버" : "멤버 \(members.count)명"
        roster.reloadData()
        if !members.isEmpty && pendingPosition == nil { roster.scrollRowToVisible(0) }
        updateControls()
    }

    private func updateControls() {
        create.isEnabled = !saving && !offline
        refresh.isEnabled = !saving
        spaces.isHidden = selected == nil
        spaces.isEnabled = !saving
        newSpace.isHidden = selected?.role != "admin"
        newSpace.isEnabled = !newSpace.isHidden && canChange
        directory.isEnabled = !saving
        add.isHidden = !canManage
        add.isEnabled = canManage && canChange
        exit.isHidden = selected == nil || personal
        exit.isEnabled = canChange
        exit.title = canManage ? "조직 삭제…" : "조직 나가기…"
        exit.toolTip = exit.title
        exit.setAccessibilityLabel(exit.title)
        exit.image = NSImage(systemSymbolName: canManage ? "trash" : "rectangle.portrait.and.arrow.right",
                             accessibilityDescription: nil)
        needsLayout = true
    }

    @objc private func showSpaces() {
        guard let selected, let panel else { return }
        panel.onExplorerAction?(.organization(selected.id))
        panel.controller?.selectPanel(.pins)
    }

    @objc private func createSpace() {
        guard newSpace.isEnabled, let selected, let panel else { return }
        panel.onExplorerAction?(.organization(selected.id))
        if panel.organizationID == selected.id { panel.newWorkspace() }
    }

    @objc private func refreshAll() {
        panel?.onExplorerAction?(.refresh)
    }
}
