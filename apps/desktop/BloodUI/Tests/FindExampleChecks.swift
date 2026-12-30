#if R6_BLOOD_TESTS
import Foundation

extension ServiceChecks {
    func searchExample(_ original: WorkspaceStore) throws {
        let initial = try original.entries()
        let host = try FindExampleHost(directory: original.url.deletingLastPathComponent())
        let store = host.example.store
        try check(store.id != original.id && store.url != original.url && host.example.titles.count == 7)
        try check(WorkspaceStore.readBinding(store.db) == nil)
        let isolated = DesktopService()
        isolated.fixture = store
        defer { isolated.finding.reset() }
        try isolated.start()
        let id = isolated.number(host.example.homeID)
        let request = Data(#"{"term":"검색","flags":0,"kind":0,"limit":500}"#.utf8)
        let receipt = try isolated.desktopFind(50, window: 0, argument: id, data: request)
        let ticket = try JSONDecoder().decode(UInt64.self, from: receipt)
        let session = try isolated.finding.session(ticket: ticket, revision: 0)
        let deadline = Date().addingTimeInterval(4)
        while session.page == nil && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
        try check(!session.hits.isEmpty && session.hits.allSatisfy { $0.item.id.workspaceID == store.id })
        try check(session.hits.contains { if case .attachment = $0.item.id.target { true } else { false } })
        try check(session.hits.contains { if case .comment = $0.item.id.target { true } else { false } })
        try check(!isolated.previewFind(0, ticket: ticket).isEmpty)
        try check(service.requireStore() === original && original.entries() == initial)
    }
}
#endif
