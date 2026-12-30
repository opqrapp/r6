#if R6_BLOOD_TESTS
import Foundation

extension ServiceChecks {
    func checkDraftSync(_ store: WorkspaceStore, _ id: UInt64) throws {
        let uuid = try service.entry(id).id
        let opened = service.documents.keys.map(service.number)
        try call(19, text: String(decoding: JSONEncoder().encode(opened), as: UTF8.self))
        let tabs = DesktopPrivateTabs(store: store, service: service)
        try check(tabs.privateOpenIDs().contains(uuid))
        try tabs.checkPrivateEdits(uuid, automatic: true)
        try call(45, text: "[\(id)]")
        try check((try? tabs.checkPrivateEdits(uuid, automatic: true)) == nil)
        try check((try? tabs.checkTransferDrafts([uuid])) == nil)
        try tabs.checkPrivateEdits(UUID().uuidString, automatic: true)
        try call(45, text: "[]")
        try tabs.checkPrivateEdits(uuid, automatic: true)
        try tabs.checkTransferDrafts([uuid])

        // Verify the local mapping without starting a network session.
        guard let source = service.documents[uuid] else { throw WorkspaceStoreError.invalidEntry }
        let data = Data(#"{"row":1,"offset":2,"endRow":2,"endOffset":4,"version":3,"following":0,"pointerRow":2,"pointerOffset":1,"viewport":2,"dirty":false,"composing":true}"#.utf8)
        let selection = try JSONDecoder().decode(DesktopSelection.self, from: data)
        guard let location = selection.location(UUID().uuidString, document: uuid,
                                               ids: source.content.ids, activity: .editing, positions: { _ in nil })
        else { throw WorkspaceStoreError.invalidEntry }
        try check(location.offset == 2 && location.endOffset == 4 && location.rowID != location.endRowID)
        try check(location.viewport == location.endRowID && location.activity == .editing)
        try check(location.pointerRowID == nil && location.pointerOffset == nil)
        var live = location
        live.pointerRowID = location.endRowID
        live.pointerOffset = 1
        let map = DesktopPresenceMap()
        map.update(source)
        let peer = PresencePeer(location: live, userID: UUID().uuidString, email: "친구@example.org", role: "editor")
        let cursor = map.project(peer, client: 23, store: store)
        try check(cursor?.row == 1 && cursor?.endRow == 2 && cursor?.endOffset == 4)
        try check(cursor?.pointerRow == 2 && cursor?.pointerOffset == 1)
        try check(cursor?.name == "친구" && cursor?.client == 23 && cursor?.viewport == 2)
        try check(call(28, id, text: String(decoding: data, as: UTF8.self)).isEmpty)
    }
}
#endif
