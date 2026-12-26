import AppKit

final class OrganizationSidebar: NSView {
    weak var panel: NavigationSidebar?
    private weak var source: WorkspaceLibrary?
    private(set) var branches: [OrganizationBranch] = []
    private var collapsed: Set<String> = []
    private var saving = false
    private(set) var offline = false

    private let heading = NSTextField(labelWithString: "조직 관리")
    private let notice = NSTextField(wrappingLabelWithString: "")
    private let progress = NSProgressIndicator()
    let create = WorkspaceButton()
    let refresh = WorkspaceButton()
    let tree = OrganizationTree()
    private let scroll = NSScrollView()

    var groups: [AccountOrganization] { branches.map(\.group) }
    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        setAccessibilityLabel("조직 관리")
        heading.font = .systemFont(ofSize: 14, weight: .semibold)
        notice.font = .systemFont(ofSize: 12)
        notice.textColor = .secondaryLabelColor
        notice.maximumNumberOfLines = 2
        progress.style = .spinning
        progress.controlSize = .small
        progress.isDisplayedWhenStopped = false
        for view in [heading, notice, progress] { addSubview(view) }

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
        create.contentTintColor = .controlAccentColor
        tree.install(in: scroll, sidebar: self)
        addSubview(scroll)
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        let w = bounds.width
        heading.frame = NSRect(x: 14, y: 12, width: max(0, w - 114), height: 21)
        create.frame = NSRect(x: w - 74, y: 8, width: 64, height: 28)
        refresh.frame = NSRect(x: w - 101, y: 9, width: 26, height: 26)
        progress.frame = refresh.frame.insetBy(dx: 5, dy: 5)
        notice.frame = NSRect(x: 14, y: 39, width: max(0, w - 28), height: 36)
        let top = notice.isHidden ? 38 : notice.frame.maxY
        let height = max(0, bounds.height - top)
        let row = tree.selectedRow
        let keepVisible = height < scroll.frame.height && row >= 0
            && tree.visibleRect.intersects(tree.rect(ofRow: row))
        scroll.frame = NSRect(x: 0, y: top, width: w, height: height)
        tree.sizeLastColumnToFit()
        if keepVisible { tree.scrollRowToVisible(row) }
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
        collapsed = Set(branches.filter { !$0.personal && !tree.isItemExpanded($0) }.map { $0.group.id })
    }

    func clear() {
        rememberCollapsed()
        for branch in branches { branch.reset() }
        branches = []
        source = nil
        tree.clear()
    }

    func configure(reload: Bool = false) {
        guard let panel, panel.controller?.visiblePanel == .organizations,
              let library = panel.explorerLibrary else { return }
        let profile = library.profile
        let list = profile.organizations.filter { $0.role == "admin" || $0.role == "member" }
        if source !== library && source != nil {
            clear()
            collapsed.removeAll()
        }
        let refreshAll = reload || source !== library || offline != library.offline
        guard refreshAll || groups != list else { return }
        rememberCollapsed()
        source = library
        offline = library.offline
        create.isEnabled = !saving && !offline
        notice.isHidden = !offline && !list.isEmpty
        notice.stringValue = offline ? "오프라인입니다. 연결 후 새로 고침을 눌러 주세요." : "소속된 조직이 없습니다."
        needsLayout = true

        tree.update {
            for branch in branches where !list.contains(branch.group) { branch.reset() }
            var reads: [Task<Void, Never>] = []
            branches = list.map { group in
                let existing = branch(for: group)
                let node = existing ?? OrganizationBranch(group, personal: group.id == profile.personalOrganizationID)
                guard !node.personal, refreshAll || existing == nil else { return node }
                if offline {
                    node.reset()
                } else {
                    // Start in list order and keep at most four reads in flight per refresh.
                    let previous = reads.count >= 4 ? reads[reads.count - 4] : nil
                    node.read(library, after: previous, in: self)
                    if let reading = node.reading { reads.append(reading) }
                }
                return node
            }
            tree.reloadData()
            for branch in branches where !offline && !branch.personal && !collapsed.contains(branch.group.id) {
                tree.expandItem(branch)
            }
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
              agents: Result<[OrganizationAgent], Error>? = nil) {
        guard source === library, !offline, !library.offline,
              let branch = branches.first(where: { $0.group.id == id }), !branch.personal else { return }
        guard library.profile.organizations.contains(branch.group),
              people.contains(where: { $0.userID == library.api.userID && $0.role == branch.group.role }) else {
            showError("조직 권한이 바뀌었습니다. 새로 고침을 눌러 주세요.", in: branch)
            return
        }
        tree.update {
            branch.replace(people, agents: agents)
            tree.reloadItem(branch, reloadChildren: true)
        }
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
        refresh.isHidden = saving
        if saving { progress.startAnimation(nil) } else { progress.stopAnimation(nil) }
        tree.update { tree.reloadData() }
    }

    @objc private func refreshAll() {
        panel?.onExplorerAction?(.refresh)
    }
}
