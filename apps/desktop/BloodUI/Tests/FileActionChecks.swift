#if R6_BLOOD_TESTS
import Foundation

extension ServiceChecks {
    func legacyFile(_ url: URL, in store: WorkspaceStore, parent: String?) throws -> Entry {
        let asset = try store.importAsset(url)
        _ = try store.create(.file, name: url.lastPathComponent, parent: parent, assetID: asset)
        return try find(url.lastPathComponent, in: call(1))
    }

    func fileActions(_ store: WorkspaceStore) throws {
        let folder = try find("외부 문서", in: call(5, text: "외부 문서")).id
        let root = store.url.deletingLastPathComponent()
        let url = root.appending(component: "나의 개요.r6")
        let outline = #"{"version":2,"rows":[{"id":1,"parent":0,"style":0,"text":"가져오는 문서"}]}"#
        try Data(outline.utf8).write(to: url, options: .withoutOverwriting)
        let document = try find("나의 개요", in: call(12, parent: folder, text: url.path))
        try check(document.parent == folder)
        try call(2, document.id)
        let input = root.appending(component: "문서 자료.txt")
        try Data("이전 자료".utf8).write(to: input)
        try call(12, parent: folder, text: input.path, success: false)
        try call(9, parent: folder, text: input.path, success: false)
        let file = try legacyFile(input, in: store, parent: service.entry(folder).id)
        let origin = try service.entry(file.id)
        let token = String(decoding: try call(627, document.id, parent: file.id), as: UTF8.self)
        let link = String(decoding: try call(628, document.id, parent: file.id), as: UTF8.self)
        let edits = outline.replacingOccurrences(of: "가져오는 문서", with: "한글" + token + link)
        try call(3, document.id, text: edits)
        let uuid = try service.entry(document.id).id
        let before = try store.load(uuid)
        try check(before.rows.first?.content.contains { $0.assetID == origin.assetID && $0.type == .file } == true)
        try check(before.rows.first?.content.contains { $0.fileID == origin.id && $0.type == .link } == true)
        guard let witness = desktopFileChoice(file.id) else { throw WorkspaceStoreError.invalidEntry }
        defer { Unmanaged<AnyObject>.fromOpaque(witness).release() }
        try check(desktopCheckChoice(witness))
        try Data("이후 자료".utf8).write(to: input)
        try call(626, file.id, text: input.path)
        try check(!desktopCheckChoice(witness))
        try check(service.entry(file.id).assetID != origin.assetID && store.load(uuid).rows == before.rows)

        let newer = [WorkspaceRow(depth: 0, content: [.init(type: .text, text: "외부 변경")])]
        _ = try store.save(uuid, revision: before.revision, rows: newer)
        let local = edits.replacingOccurrences(of: "한글", with: "사본의 내용")
        try call(3, document.id, text: local, success: false)
        let name = "편집한 사본"
        let copied = try call(625, document.id, parent: UInt64(name.utf8.count), text: name + local)
        let copy = try find(name, in: copied)
        let recovered = try store.load(service.entry(copy.id).id).rows
        try check(copy.parent == folder && store.load(uuid).rows == newer)
        try check(recovered[0].content.first?.text == "사본의 내용")
        try check(recovered[0].content.dropFirst() == before.rows[0].content.dropFirst())
        try check(recovered[0].id != before.rows[0].id)
        try call(17, document.id)
        try protectedOutline(url, data: outline)
        try untitledOutline()
    }

    private func protectedOutline(_ url: URL, data: String) throws {
        let id = service.issueID()
        let existing = try Standalone(url)
        Standalone.openFiles[id] = existing
        defer { desktopCloseFile(id) }
        let other = data.replacingOccurrences(of: "가져오는 문서", with: "수정")
        try call(39, id, parent: UInt64(url.path.utf8.count), text: url.path + other, success: false)
        try call(39, id, parent: .max, text: other, success: false)
        try check(existing.url == url && existing.original == Data(data.utf8))
        try check(Data(contentsOf: url) == existing.original)
    }

    private func untitledOutline() throws {
        let id = desktopOpenFile(nil)
        defer { desktopCloseFile(id) }
        try check(id != 0 && Standalone.openFiles[id]?.url == nil)
        let editor = desktopFileEditor(id)
        try check(editor != 0 && hg_query(editor, 35) == 1)
        try check(Array("새 문서".utf8).withUnsafeBufferPointer {
            hg_action(editor, 3, 0, 0, .max, 0, 0, 0, $0.baseAddress, $0.count)
        })
        try check(hg_query(editor, 11) == 1 && !hg_file_close(editor))
        try check(hg_action(editor, 140, 0, 0, 0, 0, 0, 0, nil, 0))
        try check(hg_query(editor, 12) == 624 && hg_query(editor, 11) == 1)
        try check(hg_action(editor, 34, 0, 0, 0, 0, 0, 0, nil, 0))
        try check(!hg_action(editor, 625, id + 1, 0, 0, 0, 0, 0, nil, 0))
        try check(hg_action(editor, 625, id, 0, 0, 0, 0, 0, nil, 0) && hg_file_close(editor))
    }
}
#endif
