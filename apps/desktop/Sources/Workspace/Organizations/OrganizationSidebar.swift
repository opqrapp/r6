import AppKit

final class OrganizationSidebar: NSView {
    weak var panel: NavigationSidebar?
    private weak var source: WorkspaceLibrary?
    private(set) var received: [ReceivedInvitation] = []
    private(set) var branches: [OrganizationBranch] = []
    private var collapsed: Set<String> = []
    private var saving = false
    var draft: OrganizationDraft? {
        didSet { if oldValue !== draft { oldValue?.popover?.dismiss() } }
    }
    var agentEdits: [String: PendingAgentEdits] = [:]
    var composing: InvitationStart?
    var invitationDrafts: [String: (email: String, message: String)] = [:]
    weak var invitationLibrary: WorkspaceLibrary?
    private(set) var offline = false

    private let heading = ExplorerHeader(title: "조직 관리")
    private let notice = NSTextField(wrappingLabelWithString: "")
    private let progress = NSProgressIndicator()
    let create = ExplorerHeader.makeButton()
    let refresh = ExplorerHeader.makeButton()
    let tree = OrganizationTree()
    private let scroll = NSScrollView()

    var creatingGroup: Bool { source != nil && draft != nil && draft?.target == nil }
    var groups: [AccountOrganization] { branches.map(\.group) }
    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        setAccessibilityLabel("조직 관리")
        heading.onToggle = { [weak self] in self?.toggleList() }
        notice.font = .r6Font(ofSize: 12)
        notice.textColor = .secondaryLabelColor
        notice.maximumNumberOfLines = 2
        progress.style = .spinning
        progress.controlSize = .small
        progress.isDisplayedWhenStopped = false
        for view in [heading, notice, progress] { addSubview(view) }

        func button(_ button: NSButton, _ symbol: String, _ help: String, _ action: Selector) {
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            button.toolTip = help
            button.setAccessibilityLabel(help)
            button.target = self
            button.action = action
            addSubview(button)
        }
        button(refresh, "arrow.clockwise", "조직과 멤버 새로 고침", #selector(refreshAll))
        button(create, "plus", "새 조직 만들기", #selector(createGroup))
        tree.install(in: scroll, sidebar: self)
        addSubview(scroll)
    }

    required init?(coder: NSCoder) { nil }

    func expandList() {
        if !heading.expanded { toggleList() }
        layoutSubtreeIfNeeded()
    }

    private func toggleList() {
        if heading.expanded, window?.firstResponder === tree {
            window?.makeFirstResponder(heading)
        }
        heading.expanded.toggle()
        updateVisibility()
    }

    private func updateVisibility() {
        scroll.isHidden = !heading.expanded
        notice.isHidden = !heading.expanded || (!offline && !branches.isEmpty)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        let headerHeight = SidebarLayout.rowHeight
        heading.frame = NSRect(x: 0, y: 0, width: max(0, w - 40), height: headerHeight)
        create.frame = NSRect(x: w - 20, y: 0, width: 20, height: headerHeight)
        refresh.frame = NSRect(x: w - 40, y: 0, width: 20, height: headerHeight)
        progress.frame = refresh.frame.insetBy(dx: 2, dy: 3)
        guard heading.expanded else { return }
        notice.frame = NSRect(x: SidebarLayout.leading, y: headerHeight, width: max(0, w - 30), height: 36)
        let top = notice.isHidden ? headerHeight : notice.frame.maxY
        let height = max(0, bounds.height - top)
        let row = tree.selectedRow
        let keepVisible = height < scroll.frame.height && row >= 0
            && tree.visibleRect.intersects(tree.rect(ofRow: row))
        let resized = w != scroll.frame.width
        scroll.frame = NSRect(x: 0, y: top, width: w, height: height)
        tree.sizeLastColumnToFit()
        if resized {
            resizeDraft()
            if !received.isEmpty {
                let rows = received.map { tree.row(forItem: $0) }.filter { $0 >= 0 }
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0
                    tree.noteHeightOfRows(withIndexesChanged: IndexSet(rows))
                }
            }
        }
        if keepVisible { tree.scrollRowToVisible(row) }
    }

    func revealInvitations() {
        guard let first = received.first else { return }
        expandList()
        let row = tree.row(forItem: first)
        if row >= 0 { tree.scrollRowToVisible(row) }
    }

    func title(for group: AccountOrganization) -> String {
        source?.profile.organizationTitle(group) ?? group.name
    }

    func branch(for group: AccountOrganization) -> OrganizationBranch? {
        branches.first { $0.group == group }
    }

    func members(in group: AccountOrganization) -> [OrganizationMember] {
        branch(for: group)?.people.map(\.member) ?? []
    }

    func canManage(_ group: AccountOrganization) -> Bool {
        group.role == "admin" && branch(for: group)?.personal == false
    }

    func canChange(_ group: AccountOrganization) -> Bool {
        guard !saving, !offline, let source, !source.offline, source === panel?.explorerLibrary,
              source.profile.organizations.contains(group), let branch = branch(for: group) else { return false }
        return !branch.personal && !branch.people.isEmpty && branch.reading == nil
    }

    private func rememberCollapsed() {
        guard !branches.isEmpty, !offline else { return }
        collapsed = Set(branches.filter { !tree.isItemExpanded($0) }.map { $0.group.id })
    }

    // Hiding the panel releases rosters, but a typed draft belongs to this window.
    func suspend() {
        if draft?.editor.isBusy != true { suspendAgentSettings() }
        let pending = draft
        dismissInvitation(keepingDraft: true)
        clearRows()
        guard let pending else { return }
        if let input = pending.editor as? InlineNameEditor,
           !pending.editor.isBusy, input.field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return
        }
        (pending.editor as? OrganizationAgentForm)?.clearToken()
        draft = pending
    }

    func clear() {
        agentEdits.removeAll()
        dismissInvitation(keepingDraft: false)
        invitationDrafts.removeAll()
        invitationLibrary = nil
        clearRows()
    }

    private func clearRows() {
        draft = nil
        rememberCollapsed()
        for branch in branches { branch.reset() }
        branches = []
        received = []
        source = nil
        tree.clear()
    }

    func configure(reload: Bool = false) {
        guard let panel, let library = panel.explorerLibrary else { return }
        checkInvitationAccess(in: library)
        checkAgentSettingsAccess(in: library)
        var dropped = false
        if let draft, draft.library !== library || draft.selectedOrganizationID != panel.organizationID ||
            draft.target.map({ !library.profile.organizations.contains($0.group) }) == true {
            self.draft = nil
            dropped = true
        }
        guard panel.controller?.visiblePanel == .organizations else { return }
        let profile = library.profile
        let list = profile.organizations.filter { $0.role == "admin" || $0.role == "member" }
        if source !== library && source != nil {
            clear()
            collapsed.removeAll()
        }
        let refreshAll = reload || source !== library || offline != library.offline
        let inbox = library.offline ? [] : library.invitations
        let changed = received.map(\.invitation) != inbox
        guard refreshAll || changed || dropped || groups != list else { return }
        rememberCollapsed()
        source = library
        offline = library.offline
        create.isEnabled = !saving && !offline
        notice.stringValue = offline ? "오프라인입니다. 연결 후 새로 고침을 눌러 주세요." : "소속된 조직이 없습니다."

        tree.update {
            if changed {
                received = inbox.map { ReceivedInvitation($0, sidebar: self) }
            }
            for branch in branches where !list.contains(branch.group) { branch.reset() }
            var reads: [Task<Void, Never>] = []
            branches = list.map { group in
                let existing = branch(for: group)
                let node = existing ?? OrganizationBranch(group, personal: group.id == profile.personalOrganizationID)
                guard refreshAll || existing == nil else { return node }
                if offline {
                    node.reset()
                } else if node.personal {
                    node.showOwner(profile)
                } else {
                    // Start in list order and keep at most four reads in flight per refresh.
                    let previous = reads.count >= 4 ? reads[reads.count - 4] : nil
                    node.read(library, after: previous, in: self)
                    if let reading = node.reading { reads.append(reading) }
                }
                return node
            }
            tree.reloadData()
            for branch in branches where !offline && !collapsed.contains(branch.group.id) {
                tree.expandItem(branch)
            }
        }
        updateVisibility()
    }

    func refreshPending(in library: WorkspaceLibrary) {
        guard source === library, !library.offline, !offline, !saving, draft == nil, composing == nil,
              panel?.controller?.visiblePanel == .organizations, heading.expanded else { return }
        var previous: Task<Void, Never>?
        for branch in branches where !branch.pending.isEmpty && tree.isItemExpanded(branch) && branch.reading == nil {
            branch.read(library, after: previous, in: self, background: true)
            previous = branch.reading
        }
    }

    func reloadMembers(of group: AccountOrganization, library: WorkspaceLibrary) {
        guard source === library, !offline, !library.offline,
              let branch = branch(for: group), !branch.personal else { return }
        tree.update {
            branch.read(library, after: nil, in: self)
            tree.reloadItem(branch, reloadChildren: true)
        }
    }

    func show(_ people: [OrganizationMember], in id: String, library: WorkspaceLibrary,
              agents: Result<[OrganizationAgent], Error>? = nil,
              invitations: Result<[OrganizationInvitation], Error>? = nil) {
        guard source === library, !offline, !library.offline,
              let branch = branches.first(where: { $0.group.id == id }), !branch.personal else { return }
        guard library.profile.organizations.contains(branch.group),
              people.contains(where: { $0.userID == library.api.userID && $0.role == branch.group.role }) else {
            if draft?.target?.group.id == id { draft = nil }
            keepAgentSettings(in: id, agents: [])
            if composing?.group.id == id { dismissInvitation(keepingDraft: false) }
            showError("조직 권한이 바뀌었습니다. 새로 고침을 눌러 주세요.", in: branch)
            return
        }
        tree.update {
            branch.replace(people, agents: agents, invitations: invitations)
            if case .success(let list) = agents { keepAgentSettings(in: id, agents: list) }
            tree.reloadItem(branch, reloadChildren: true)
        }
    }

    func updateInvitation(_ invitation: OrganizationInvitation?, replacing old: OrganizationInvitation?,
                          in group: AccountOrganization, library: WorkspaceLibrary) {
        guard source === library, let branch = branch(for: group), canManage(group) else { return }
        guard branch.reading == nil, !branch.people.isEmpty else {
            reloadMembers(of: group, library: library)
            return
        }
        var list = branch.pending.map(\.invitation).filter { $0.id != old?.id && $0.id != invitation?.id }
        if let invitation { list.insert(invitation, at: 0) }
        show(members(in: group), in: group.id, library: library, invitations: .success(list))
    }

    func showError(_ message: String, in branch: OrganizationBranch) {
        tree.update {
            branch.reset(message: message, failed: true)
            tree.reloadItem(branch, reloadChildren: true)
        }
    }

    func setSaving(_ value: Bool) {
        saving = value
        create.isEnabled = !saving && !offline
        for row in received { row.setEnabled(create.isEnabled) }
        refresh.isHidden = saving
        if saving { progress.startAnimation(nil) } else { progress.stopAnimation(nil) }
        tree.update { tree.reloadData() }
    }

    @objc private func refreshAll() {
        panel?.onExplorerAction?(.refresh)
    }
}
