#if R6_BLOOD_TESTS
import Foundation

extension ServiceChecks {
    func clipboard() throws {
        guard let store = service.fixture else { throw WorkspaceStoreError.corrupt }
        let folder = try find("보관", in: call(5, text: "보관")).id
        let child = try find("보관 하위", in: call(5, parent: folder, text: "보관 하위")).id
        let doc = try find("회의자료", in: call(4, text: "회의자료")).id
        let file = try find("첨부.txt", in: call(1)).id
        let marker = UUID().uuidString
        let capture = #"{"items":[\#(doc),\#(file)],"marker":"\#(marker)"}"#
        try call(61, text: capture)
        try call(63, folder, text: UUID().uuidString, success: false)
        let copies = try JSONDecoder().decode([UInt64].self, from: call(63, folder, text: marker))
        try check(copies.count == 2)
        let docCopy = try service.entry(copies[0])
        let fileCopy = try service.entry(copies[1])
        let parent = try service.entry(folder).id
        try check(docCopy.parent == parent && fileCopy.parent == parent)
        try check(store.load(docCopy.id).rows.first?.id != store.load(service.entry(doc).id).rows.first?.id)
        try check(fileCopy.assetID != nil && fileCopy.assetID == service.entry(file).assetID)
        try call(63, folder, text: marker)
        try call(63, folder, text: marker)
        try check(list(call(1)).entries.filter { $0.parent == folder && $0.name.hasSuffix(".txt") }.count == 3)
        let before = try store.explorerEntries()
        try call(61, text: #"{"items":[\#(folder),\#(child)],"marker":"\#(marker)"}"#)
        try call(63, text: marker, success: false)
        try check(store.explorerEntries() == before)
        guard let captured = service.fileClipboard else { throw WorkspaceStoreError.corrupt }
        let roots = captured.items.map(\.entry)
        try check(roots.count == 1 && roots.first?.id == parent)
        let tree = try store.transferSelection(roots)
        try check(tree.contains(docCopy) && tree.contains(fileCopy))
        try call(62, text: #"{"items":[\#(folder),\#(child)],"marker":"\#(marker)"}"#)
        try call(63, child, text: marker, success: false)
        let target = try find("대상", in: call(5, text: "대상")).id
        try call(63, target, text: marker)
        try check(service.entry(folder).parent == service.entry(target).id)
        try check(service.entry(child).parent == parent)
        try call(63, text: marker, success: false)
        try call(65, child, text: "[\(doc),\(file)]")
        try check(service.entry(doc).parent == service.entry(child).id)
        try check(service.entry(file).parent == service.entry(child).id)
        try call(66, target, text: "[\(folder)]", success: false)
    }
}
#endif
