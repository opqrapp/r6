#if R6_BLOOD_TESTS
import Foundation

extension ServiceChecks {
    func clipboard() throws {
        guard let store = service.fixture else { throw WorkspaceStoreError.corrupt }
        let folder = try find("보관", in: call(5, text: "보관")).id
        let legacy = try store.create(.folder, name: "보관 하위", parent: service.entry(folder).id)
        let child = service.number(legacy.id)
        let doc = try find("회의자료", in: call(4, parent: folder, text: "회의자료")).id
        let file = try find("첨부.txt", in: call(1)).id
        let marker = UUID().uuidString
        let capture = #"{"items":[\#(doc),\#(file)],"marker":"\#(marker)"}"#
        try call(61, text: capture)
        try call(63, folder, text: UUID().uuidString, success: false)
        try call(63, folder, text: marker, success: false)
        try call(61, text: #"{"items":[\#(doc)],"marker":"\#(marker)"}"#)
        try call(63, text: marker, success: false)
        let copies = try JSONDecoder().decode([UInt64].self, from: call(63, folder, text: marker))
        try check(copies.count == 1)
        let docCopy = try service.entry(copies[0])
        let parent = try service.entry(folder).id
        try check(docCopy.parent == parent)
        try check(store.load(docCopy.id).rows.first?.id != store.load(service.entry(doc).id).rows.first?.id)
        try call(63, folder, text: marker)
        try call(63, folder, text: marker)
        try check(list(call(1)).entries.filter { $0.parent == folder && $0.name.hasPrefix("회의자료") }.count == 4)
        let before = try store.explorerEntries()
        try call(61, text: #"{"items":[\#(folder),\#(child)],"marker":"\#(marker)"}"#)
        try call(63, text: marker, success: false)
        try check(store.explorerEntries() == before)
        guard let captured = service.fileClipboard else { throw WorkspaceStoreError.corrupt }
        let roots = captured.items.map(\.entry)
        try check(roots.count == 1 && roots.first?.id == parent)
        let tree = try store.transferSelection(roots)
        try check(tree.contains(docCopy) && tree.contains(legacy))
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
