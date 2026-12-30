#if R6_BLOOD_TESTS
import Foundation

extension ServiceChecks {
    // Keep this account offline. Only local packages and the presentation step
    // are used here. No transfer request or approval is sent.
    func inactiveReview(_ fixture: WorkspaceStore) throws {
        let root = fixture.url.deletingLastPathComponent()
        let api = AccountAPI(server: "http://127.0.0.1:8787", userID: UUID().uuidString, sessionToken: "")
        let group = AccountOrganization(id: UUID().uuidString, name: "개인", role: "admin")
        let profile = AccountProfile(userID: api.userID, email: "test@example.invalid",
                                     personalOrganizationID: group.id, organizations: [group])
        let library = try WorkspaceLibrary(api: api, profile: profile, offline: true, applicationSupport: root)
        let account = WorkspaceAccount(userID: api.userID, organizationID: group.id, localOnly: true)

        func package(_ name: String) throws -> OpenWorkspace {
            let url = root.appending(component: name + ".r6workspace")
            let store = try WorkspaceStore(url: url, create: true)
            let binding = SyncBinding(server: api.server, workspace: UUID().uuidString, account: account)
            try store.enableSync(server: api.server, workspace: binding.workspace, publish: false, account: account)
            try library.remember(WorkspaceCopy(name: name, path: url.path, localID: store.id,
                                               organizationID: group.id, requestID: UUID().uuidString,
                                               remoteID: binding.workspace))
            return try OpenWorkspace(store: store, lease: WorkspaceLease(url: url), binding: binding)
        }

        let source = try package("검토 원본")
        let target = try package("검토 대상")
        guard let from = library.choices.first(where: { $0.copy?.matches(source) == true }),
              let to = library.choices.first(where: { $0.copy?.matches(target) == true }) else {
            throw WorkspaceStoreError.corrupt
        }
        let context = TransferContext(owner: fixture, origin: from, source: source, target: target,
                                      destination: to, library: library)
        let service = DesktopService()
        let item = try source.store.create(.document, name: "다른 공간의 문서", parent: nil)
        let folder = try target.store.create(.folder, name: "받는 폴더", parent: nil)
        let plan = try TransferPlan(source: source.store, target: target.store, root: item, move: true, folder: folder)
        let title = try context.checkPackages(service, plan: plan)
        try check((try? context.check(service, plan: plan)) == nil)
        try check(try context.endpoint(for: source) == nil)
        let tabs = service.tabs
        let handle = service.number("현재 탭")
        service.selected = handle
        let selection = DesktopTransfer.Selection(root: item, document: handle, destination: to, move: true,
                                                  origin: from, folder: folder, choseFolder: true, fromDrop: true)
        let result = try service.presentReview(selection, plan: plan, title: title, scope: "개인", source: source.store)
        try check(!result.switched && result.jump == 0 && result.rows.last?.op == 189)
        try check(service.transfer.review?.selection.origin?.id == from.id && service.selected == handle)
        try check(service.transfer.review?.selection.document == handle && service.tabs === tabs)
        _ = try service.execute(647, id: 0, parent: 0, data: Data())
        try check(service.transfer.review == nil && service.tabs === tabs && service.selected == handle)
        try check(source.store.entries() == [item] && target.store.entries() == [folder])
        let activeTarget = TransferContext(owner: target.store, origin: from, source: source, target: target,
                                           destination: to, library: library)
        let normal = service.number(folder.id)
        try check(activeTarget.targetHandle(folder.id, service: service) == normal)
        try check(context.targetHandle(folder.id, service: service) != normal)
        try crossWindowDestination(service, context: context, item: item, folder: folder)
        try inactiveDrafts(service, context: context, plan: plan)
        try library.changeAccess(CollaborationAccess(role: .viewer, documentID: nil), for: from.id)
        try check((try? context.checkPackages(service, plan: plan)) == nil)
    }

    private func inactiveDrafts(_ service: DesktopService, context: TransferContext, plan: TransferPlan) throws {
        let store = context.source.store
        try store.prepareDraftFolder()
        let draft = try store.newPrivateTab()
        try check(draft.isDraft && (try? store.transferSelection([draft])) == nil)
        service.tabs.editing.insert(draft.id)
        let detached = try context.sourceDrafts(service)
        try check(detached.store === store)
        try detached.checkTransferDrafts([draft.id])
        let tabs = TabStore()
        let drafts = DesktopPrivateTabs(store: store, service: service, tabs: tabs)
        service.background[store.id] = BackgroundSpace(workspace: context.source, tabs: tabs, worker: nil,
                                                       drafts: drafts, comments: nil)
        try check(context.sourceTabs(service) === tabs && context.sourceDrafts(service) === drafts)
        tabs.editing.insert(draft.id)
        try check((try? drafts.checkTransferDrafts([draft.id])) == nil)
        tabs.editing.insert(plan.root.id)
        try check((try? context.checkPackages(service, plan: plan)) == nil)
        tabs.editing.removeAll()
        _ = try context.checkPackages(service, plan: plan)
    }

    private func crossWindowDestination(_ service: DesktopService, context: TransferContext,
                                        item: WorkspaceEntry, folder: WorkspaceEntry) throws {
        let cache = service.sidebarSpaces
        let target = DesktopSpaces.Key(window: 17, space: service.spaceNumber(context.destination.id))
        let source = DesktopSpaces.Key(window: 0, space: service.spaceNumber(context.source.binding.workspace))
        try cache.finish(source, job: cache.begin(source), entries: [item], service: service)
        try cache.finish(target, job: cache.begin(target), entries: [folder], service: service)
        let row = DesktopExplorerItem(item) { cache.number($0, space: source.space, service: service) }
        let drop = DesktopSpaceDrop(source: source.space, window: source.window, items: [row],
                                    folder: context.targetHandle(folder.id, service: service), moving: true)
        var request = DesktopRequest(panel: 10, command: 253, target: target.space, text: "", window: target.window)
        try check(service.dropFolder(drop, request: request, active: false) == folder)
        request.window = source.window
        try check((try? service.dropFolder(drop, request: request, active: false)) == nil)
        try check(cache.captured(row.id, space: source.space, window: drop.window) == item)
    }
}
#endif
