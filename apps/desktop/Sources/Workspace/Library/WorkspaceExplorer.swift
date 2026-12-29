import AppKit

extension WorkspaceApplication {
    func connectExplorer(_ owner: WorkspaceWindow, library: WorkspaceLibrary) {
        owner.finding.application = self
        owner.sidebar.onExpand = { [weak self, weak owner] choice in
            guard let self, let owner, let library = current, owner.remoteID != choice.id else { return }
            let store = openSpaces.first { $0.store.url.path == choice.copy?.path }?.store
            owner.previews.expand(choice, library: library, sidebar: owner.sidebar, opened: store)
        }
        owner.sidebar.onCollapse = { [weak owner] choice in owner?.previews.collapse(choice) }
        owner.sidebar.onSpaceAction = { [weak self, weak owner] choice, action, entry, keepFocus in
            guard let self, let owner else { return }
            if let edit = EntryNameEdit(action, entry: entry) {
                owner.editEntryName(edit, in: choice)
                return
            }
            performExplorerAction(.open(choice), from: owner, itemAction: action, entry: entry, keepFocus: keepFocus)
        }
        owner.panel.onExplorerAction = { [weak self, weak owner] action in
            guard let self, let owner else { return }
            performExplorerAction(action, from: owner)
        }
        owner.panel.onInlineAction = { [weak self, weak owner, weak library] action, completion in
            guard let self, let owner, let library, current === library else {
                completion(AccountError.notFound)
                return
            }
            performExplorerAction(action, from: owner, completion: completion)
        }
        configure(owner, library: library)
    }

    func configure(_ owner: WorkspaceWindow, library: WorkspaceLibrary, reload: Bool = false) {
        guard let id = owner.remoteID else { return }
        let name = library.displayName(for: owner.store.url) ?? owner.store.name
        if owner.displayName != name { owner.updateName(name) }
        if let binding = owner.syncUI.binding, binding.workspace == id {
            owner.collaboration.configure(in: owner, library: library, binding: binding)
        }
        owner.panel.configureExplorer(library: library, currentID: id)
        owner.finding.catalogChanged(in: owner, force: reload)
        var choices = library.choices
        // A comparison window shows its own entries under an explicitly labelled root.
        if let copy = library.copies.first(where: { $0.path == owner.store.url.path }),
           copy.isRecovery == true {
            choices.removeAll { $0.id == id }
            choices.insert(WorkspaceChoice(id: id, name: name, organizationID: copy.organizationID,
                                           remote: nil, copy: copy, isDefault: false), at: 0)
        }
        if reload { owner.previews.cancelAll() }
        owner.sidebar.configure(profile: library.profile, choices: choices, currentID: id, offline: library.offline)
        if reload {
            for choice in choices where choice.id != id && owner.sidebar.isExpanded(choice) {
                owner.sidebar.onExpand?(choice)
            }
        }
    }

    func updateExplorers(_ library: WorkspaceLibrary, reload: Bool = false) {
        for owner in windows where owner.window?.isExcludedFromWindowsMenu == false {
            configure(owner, library: library, reload: reload)
        }
    }

    func refreshExplorer(_ library: WorkspaceLibrary, manual: Bool = false, background: Bool = false) {
        catalogRefresh?.cancel()
        catalogRefresh = Task { [weak self] in
            guard let self else { return }
            do {
                // A first upload may finish while a rename or trash request is in flight.
                await operation?.value
                try requireCurrent(library)
                let before = (library.profile, library.available, library.trash, library.offline)
                // A cache write failure must not prevent applying confirmed revocations.
                var cacheFailure: Error?
                try await library.refresh(onCacheFailure: { cacheFailure = $0 })
                try requireCurrent(library)
                if !background || cacheFailure != nil ||
                    before != (library.profile, library.available, library.trash, library.offline) {
                    try applyCatalog(library, reload: !background)
                }
                if manual, let cacheFailure { report(cacheFailure) }
                try await refreshInvitations(library, background: background)
            } catch {
                guard !Task.isCancelled, current === library else { return }
                if !background { updateExplorers(library) }
                if manual { report(error) }
            }
        }
    }

    func applyCatalog(_ library: WorkspaceLibrary, reload: Bool) throws {
        try requireCurrent(library)
        let removed = Set(library.trash.map(\.id))
        let organizations = library.profile.organizationsByID
        let visible = Set(library.available.map(\.id))
        for space in openSpaces {
            guard let binding = try WorkspaceStore.readBinding(space.store.db),
                  let account = binding.account else { continue }
            let group = organizations[account.organizationID]
            let access = space.access
            let missing = access.map { $0.role != .owner } == true && !visible.contains(binding.workspace)
            if removed.contains(binding.workspace) || group == nil ||
                (library.offline ? group?.allowsWorkspace(access) != true : missing) {
                revoke(space)
            } else {
                if let name = library.displayName(for: space.store.url), name != space.name {
                    space.name = name
                    for owner in space.selectedWindows { owner.updateName(name) }
                    for host in space.windows { host.paneView.render(in: host) }
                }
                if space.sync.binding != nil { space.updateAccess(library.access(for: binding, at: space.store.url)) }
            }
        }
        try requireCurrent(library)
        updateExplorers(library, reload: reload)
    }

    private func performExplorerAction(_ action: WorkspaceExplorerAction, from owner: WorkspaceWindow,
                                       itemAction: WorkspaceAction = .open, entry: WorkspaceEntry? = nil,
                                       keepFocus: Bool = false, completion: ((Error?) -> Void)? = nil) {
        guard let library = current, windows.contains(where: { $0 === owner }),
              owner.window?.isExcludedFromWindowsMenu == false else {
            completion?(AccountError.notFound)
            return
        }
        if case .organization(let id) = action {
            owner.panel.organizationID = id
            owner.panel.organizations.configure()
            return
        }
        // The second click can arrive while the first is opening a different workspace.
        if let operation, itemAction == .keepOpen, let entry, case .open(let choice) = action {
            Task { [weak owner] in
                await operation.value
                guard let owner, let space = owner.finding.application?.openSpaces.first(where: {
                    $0.remoteID == choice.id && (choice.copy == nil || choice.copy?.localID == $0.store.id)
                }), let (target, tab) = space.owner(of: entry.id, preferring: owner) else { return }
                target.keepTab(tab)
                if target.paneLayout.activeTab?.id == tab, target.sidebar.selection?.id == entry.id,
                   target.window?.firstResponder === target.sidebar.tree {
                    target.activateTab(tab)
                }
            }
            return
        }
        guard operation == nil, !owner.importing, owner.window?.attachedSheet == nil else {
            if let completion { completion(SyncFailure.busy) }
            else { NSSound.beep() }
            return
        }
        if case .refresh = action {
            refreshExplorer(library, manual: true)
            for window in windows { window.panel.organizations.configure(reload: true) }
            return
        }
        if case .open(let choice) = action, entry == nil, itemAction == .open, choice.sharedAccess?.documentID == nil,
           let copy = choice.copy,
           let other = windows.first(where: { $0 !== owner && $0.hostedSpaces[copy.localID] != nil }) {
            guard other.window?.isExcludedFromWindowsMenu == false else { return }
            if let tab = other.paneLayout.tabIDs.first(where: { other.panes.contents[$0]?.space.store.id == copy.localID }) {
                other.activateTab(tab)
            }
            other.window?.makeKeyAndOrderFront(nil)
            return
        }
        runOperation(completion: completion) { [weak self] library in
            guard let self else { return }
            // Failed registrations and rejected copies also change the local list.
            defer {
                if current === library { updateExplorers(library) }
            }
            switch action {
            case .open(let choice):
                let space = try await documentSpace(choice, library: library)
                try requireOpen(owner, library: library)
                let refocus = keepFocus && owner.window?.firstResponder === owner.sidebar.tree
                if let entry, entry.kind == .document, itemAction.opensEntry {
                    let target = try openTab(entry.id, in: space, from: owner,
                                             preview: itemAction != .keepOpen, library: library)
                    if refocus { target.window?.makeFirstResponder(target.sidebar.tree) }
                } else if let shared = choice.sharedAccess?.documentID, entry == nil && itemAction == .open {
                    try openTab(shared, in: space, from: owner, preview: false, library: library)
                } else if entry == nil && itemAction == .open {
                    guard let lease = space.lease, let binding = try WorkspaceStore.readBinding(space.store.db) else {
                        throw AccountError.notFound
                    }
                    let opened = OpenWorkspace(store: space.store, lease: lease, binding: binding)
                    try replace(owner, with: opened, entry: nil, library: library)
                } else {
                    let target = try showSpace(space, from: owner, library: library)
                    target.performPreviewAction(itemAction, in: choice, entry: entry)
                }
                if choice.remote == nil { refreshExplorer(library) }
            case .create(let name, let organization):
                guard !library.offline else { throw WorkspaceIssue("인터넷 연결 후 다시 시도하세요.") }
                let opened = try await library.create(name: name, organizationID: organization)
                try replace(owner, with: opened, entry: nil, library: library)
                if owner.isPanelVisible(.organizations) { owner.showPanel(.pins) }
                refreshExplorer(library)
            case .rename(let remote, let name):
                try await library.rename(remote, to: name)
            case .moveToTrash(let remote):
                try await trashWorkspace(remote, library: library)
            case .restore(let remote):
                try await library.restore(remote)
            case .manage(let change):
                try await manageOrganization(change, from: owner, library: library)
            case .organization, .refresh: return
            }
        }
    }

    func replace(_ owner: WorkspaceWindow, with opened: OpenWorkspace, entry: WorkspaceEntry?,
                 library: WorkspaceLibrary) throws {
        try requireCurrent(library)
        guard windows.contains(where: { $0 === owner }), owner.window?.isExcludedFromWindowsMenu == false,
              owner.remoteID != nil else { throw CancellationError() }
        guard !windows.contains(where: { $0 !== owner && $0.hostedSpaces[opened.store.id] != nil }) else {
            throw WorkspaceIssue("같은 워크스페이스의 다른 사본이 열려 있습니다. 먼저 해당 창을 닫아 주세요.")
        }
        if let binding = try opened.store.syncBinding() {
            guard binding == opened.binding else { throw SyncFailure.invalid }
            _ = try SyncEndpoint(api: library.api, binding: binding)
        }
        let name = library.displayName(for: opened.store.url) ?? opened.store.name
        try owner.changeWorkspace(to: opened, entry: entry, name: name) {
            if owner.store !== opened.store { try finishUploads(owner.space, library: library) }
        } configure: {
            owner.panel.organizationID = opened.binding.account?.organizationID
            configure(owner, library: library)
        }
        try authorize(owner, library: library)
    }
}

private extension WorkspaceWindow {
    // The catalog and folder contents may have changed while the workspace was opening.
    func performPreviewAction(_ action: WorkspaceAction, in choice: WorkspaceChoice, entry: WorkspaceEntry?) {
        guard remoteID == choice.id, panel.activeOrganizationID == choice.organizationID,
              !importing, window?.attachedSheet == nil else { NSSound.beep(); return }
        if let entry {
            guard let current = space.explorerEntries.first(where: { $0.id == entry.id && $0.kind == entry.kind }) else {
                showError(WorkspaceIssue("선택한 항목을 찾을 수 없습니다. 탐색기를 새로 고쳐 주세요."))
                return
            }
            performAction(action, current)
        } else if action != .open {
            performAction(action, nil)
        }
    }
}
