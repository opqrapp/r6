#if R6_BLOOD_TESTS
import Foundation

extension ServiceChecks {
    private struct Preview: Decodable {
        let pending: Bool
        let entries: [DesktopExplorerItem]
    }

    func checkWorkspaceDrags() throws {
        guard let fixture = service.fixture else { throw WorkspaceStoreError.corrupt }
        let root = fixture.url.deletingLastPathComponent()
        let source = try WorkspaceStore(url: root.appending(component: "drag-source.r6workspace"), create: true)
        let folder = try source.create(.folder, name: "폴더", parent: nil)
        let child = try source.create(.document, name: "하위", parent: folder.id)
        let other = try source.create(.document, name: "다른 문서", parent: nil)
        let selected = [folder, child, other]
        let space = service.spaceNumber(source.id)
        let cache = service.sidebarSpaces
        defer { cache.reset() }

        // The fixture has no account. Production cannot preview a guessed package handle.
        try call(644, space, success: false)
        try call(645, space, success: false)
        try checkSpaceAccess()
        try inactiveReview(fixture)
        let rows = try previewRows(space, selected)
        let payload = String(decoding: try JSONEncoder().encode(rows), as: UTF8.self)
        let json = #"{"source":\#(space),"window":0,"items":\#(payload),"folder":0,"moving":true}"#
        let drop = try JSONDecoder().decode(DesktopSpaceDrop.self, from: Data(json.utf8))
        let captured = try drop.selected { try cache.captured($0, space: space, window: drop.window) }
            number: { cache.number($0, space: space, service: service) }
        try check(drop.moving && drop.source == space && captured.count == selected.count)
        try check(Set(captured.map(\.id)) == Set(selected.map(\.id)))
        try check((try? drop.selected(resolve: { _ in other }, number: service.number)) == nil)
        try check((try? cache.captured(rows[0].id, space: space, window: 1)) == nil)
        try check(DesktopSpaceDrop.resolve(captured, in: source) == captured)
        let tabs = TabStore()
        tabs.editing.insert(child.id)
        try check((try? DesktopSpaceDrop.roots([folder], store: source, tabs: tabs)) == nil)
        tabs.editing.removeAll()
        let roots = try DesktopSpaceDrop.roots(captured, store: source, tabs: tabs)
        try check(roots == [folder, other])
        try check((try? TransferPlan(source: source, target: fixture, root: other, move: false)) == nil)
        try checkDragReceipt(source, roots: [child, other])
        try source.update(child.id, name: "바뀐 이름", parent: folder.id)
        try check((try? DesktopSpaceDrop.resolve(captured, in: source)) == nil)
        cache.reset(keepingIDs: true)
        try check((try? cache.captured(rows[0].id, space: space, window: 0)) == nil)
        try check(service.spaceNumber(source.id) == space)
        cache.reset()
        try check(service.spaceNumber(source.id) != space)
    }

    private func previewRows(_ space: UInt64, _ items: [WorkspaceEntry]) throws -> [DesktopExplorerItem] {
        let cache = service.sidebarSpaces
        let first = DesktopSpaces.Key(window: 0, space: space)
        let second = DesktopSpaces.Key(window: 1, space: space)
        let stale = cache.begin(first)
        let current = cache.begin(first)
        let separate = cache.begin(second)
        try check((try? cache.finish(first, job: stale, entries: [], service: service)) == nil)
        try check(JSONDecoder().decode(Preview.self, from: cache.poll(first)).pending)
        try cache.finish(first, job: current, entries: items, service: service)
        try cache.finish(second, job: separate, entries: items, service: service)
        let result = try JSONDecoder().decode(Preview.self, from: cache.poll(first))
        let other = try JSONDecoder().decode(Preview.self, from: cache.poll(second))
        try check(!result.pending && result.entries.count == items.count)
        try check(other.entries.map(\.id) == result.entries.map(\.id))
        let folder = result.entries[0]
        try check(folder.kind == 2 && folder.parent == 0 && result.entries.contains { $0.parent == folder.id })
        try check(folder.id != service.number(items[0].id))
        let third = DesktopSpaces.Key(window: 1, space: service.issueID())
        try cache.finish(third, job: cache.begin(third), entries: items, service: service)
        try check((try? cache.captured(folder.id, space: third.space, window: 1)) == nil)
        try call(646, space, parent: 1)
        try check((try? cache.poll(second)) == nil)
        try check((try? cache.poll(third)) != nil)
        try call(646, 0, parent: 1)
        try check((try? cache.poll(third)) == nil)
        try check(cache.captured(folder.id, space: space, window: 0) == items[0])
        return result.entries
    }

    private func checkDragReceipt(_ source: WorkspaceStore, roots: [WorkspaceEntry]) throws {
        let url = source.url.deletingLastPathComponent().appending(component: "drag-target.r6workspace")
        let target = try WorkspaceStore(url: url, create: true)
        let parent = try target.create(.folder, name: "상위", parent: nil)
        let folder = try target.create(.folder, name: "대상", parent: parent.id)
        let stale = try TransferPlan(source: source, target: target, root: roots[0], move: false, folder: folder)
        try check(stale.folderPath == "상위  ›  대상")
        try target.update(parent.id, name: "다른 위치", parent: nil)
        try check((try? stale.commitLocal(source, target)) == nil)
        let plan = try TransferPlan(source: source, target: target, root: roots[0], move: false,
                                    including: Array(roots.dropFirst()), folder: folder)
        try check(plan.scope(from: "팀", to: "개인", personal: "개인") == "사본은 현재 나만 볼 수 있어요")
        try check(target.entries().count == 2)
        let ids = try plan.commitLocal(source, target)
        let space = service.spaceNumber(target.id)
        let cache = service.sidebarSpaces
        let key = DesktopSpaces.Key(window: 0, space: space)
        let transferred = roots.compactMap { ids[$0.id] }.map { cache.number($0, space: space, service: service) }
        try check(transferred.count == roots.count)
        try cache.finish(key, job: cache.begin(key), entries: target.entries(), service: service)
        let result = try transferred.map { try cache.captured($0, space: space, window: 0) }
        try check(result.map(\.name) == roots.map(\.name) && result.allSatisfy { $0.parent == folder.id })
        try check(source.entries().count == 3 && target.entries().count == 4)
    }

    private func checkSpaceAccess() throws {
        let owner = AccountOrganization(id: "group", name: "조직", role: "admin")
        let member = AccountOrganization(id: "group", name: "조직", role: "member")
        let guest = AccountOrganization(id: "group", name: "조직", role: "guest")
        var copy = WorkspaceCopy(name: "공간", path: "", localID: "local", organizationID: owner.id,
                                 requestID: "request", remoteID: "remote")
        func choice() -> WorkspaceChoice {
            WorkspaceChoice(id: "remote", name: copy.name, organizationID: owner.id, remote: nil,
                            copy: copy, isDefault: false)
        }
        try check(DesktopSpace.allowsTransfer(choice(), group: owner))
        copy.isRecovery = true
        try check(!DesktopSpace.allowsTransfer(choice(), group: owner))
        copy.isRecovery = false
        copy.access = CollaborationAccess(role: .editor, documentID: nil, inherited: true)
        try check(DesktopSpace.allowsTransfer(choice(), group: member))
        copy.access = CollaborationAccess(role: .editor, documentID: nil)
        try check(DesktopSpace.allowsOrganizing(choice(), group: guest))
        try check(!DesktopSpace.allowsTransfer(choice(), group: guest))
        copy.access = CollaborationAccess(role: .editor, documentID: "document")
        try check(!DesktopSpace.allowsOrganizing(choice(), group: guest))
        try check(!DesktopSpace.allowsTransfer(choice(), group: member))
        try check(!DesktopSpace.allowsTransfer(choice(), group: guest))
        copy.access = CollaborationAccess(role: .viewer, documentID: nil)
        try check(!DesktopSpace.allowsTransfer(choice(), group: owner))
    }
}
#endif
