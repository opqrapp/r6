import CoreGraphics
import Foundation

func checkPaneLayoutRestore() {
    let area = CGRect(x: 12, y: 32, width: 1_205, height: 805)
    let a = UUID(), b = UUID(), c = UUID()
    var layout = PaneLayout()
    precondition(layout.newTab(a) && layout.newTab(b))
    let left = layout.activePane!
    precondition(layout.split(left, adding: c, toward: .right, in: area))
    let right = layout.activePane!
    precondition(layout.toggleZoom(right))
    let saved = layout
    precondition(layout.closeTab(c) && layout.activePane == left && layout.zoomed == nil)
    precondition(layout.restoreTab(c, from: saved, in: area) && layout == saved)
    precondition(!layout.restoreTab(c, from: saved, in: area) && layout == saved)
    precondition(layout.closeTab(a) && layout.restoreTab(a, from: saved, in: area))
    precondition(layout.tabIDs == saved.tabIDs && layout.activeTab?.id == a && layout.zoomed == nil)
    precondition(layout.group(left)?.lastOpened == a)
    precondition(layout.closeTab(c) && layout.restoreTab(c, from: saved, in: .zero))
    precondition(layout.groups.count == 1 && layout.tabIDs == [a, b, c])

    var destination = PaneLayout()
    precondition(destination.newTab(UUID(), preview: true))
    let first = destination.activeGroup!
    precondition(destination.appendWindow(saved) && destination.activeGroup == first)
    precondition(destination.groups == [first] + saved.groups && destination.tabIDs.last == c)
    let combined = destination
    precondition(!destination.appendWindow(saved) && destination == combined)
    checkArchiveValidation(combined, a: a, b: b)
    checkOpenOrderArchive()
    checkLegacyPaneLayout()
    checkLegacyOverflow()
}

private func checkOpenOrderArchive() {
    let a = UUID(), b = UUID(), c = UUID()
    var layout = PaneLayout()
    precondition(layout.newTab(a) && layout.newTab(b) && layout.newTab(c))
    let pane = layout.activePane!
    precondition(layout.moveTab(b, to: pane, at: 2) && layout.selectTab(a))
    precondition(layout.tabIDs == [a, c, b] && layout.activeGroup?.lastOpened == c)
    guard let data = try? PropertyListEncoder().encode(layout),
          var saved = try? PropertyListDecoder().decode(PaneLayout.self, from: data),
          var plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
          var groups = plist["groups"] as? [[String: Any]] else { preconditionFailure("탭 순서 저장 실패") }
    precondition(saved == layout)
    precondition(saved.closeTab(c) && saved.activeGroup?.lastOpened == b)
    precondition(saved.closeTab(b) && saved.activeGroup?.lastOpened == a)

    func restored(with order: [UUID]?) -> PaneLayout? {
        groups[0]["openOrder"] = order?.map(\.uuidString)
        plist["groups"] = groups
        guard let bytes = try? PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
        else { preconditionFailure("탭 순서 검사 데이터 생성 실패") }
        return try? PropertyListDecoder().decode(PaneLayout.self, from: bytes)
    }
    precondition(restored(with: [a, b, b]) == nil && restored(with: [a, b, UUID()]) == nil)
    precondition(restored(with: [a, b]) == nil)
    guard var old = restored(with: nil) else { preconditionFailure("이전 탭 순서 복원 실패") }
    precondition(old.activeGroup?.lastOpened == a)
    precondition(old.selectTab(b) && old.activeGroup?.lastOpened == a)
}

private func checkArchiveValidation(_ saved: PaneLayout, a: UUID, b: UUID) {
    guard let data = try? JSONEncoder().encode(saved),
          let object = String(data: data, encoding: .utf8) else { preconditionFailure("배치 인코딩 실패") }
    let restored = try? JSONDecoder().decode(PaneLayout.self, from: data)
    precondition(restored == saved)
    let duplicate = object.replacingOccurrences(of: a.uuidString, with: b.uuidString)
    precondition((try? JSONDecoder().decode(PaneLayout.self, from: Data(duplicate.utf8))) == nil)
    guard let encoded = try? PropertyListEncoder().encode(saved),
          let plist = try? PropertyListSerialization.propertyList(from: encoded, format: nil) as? [String: Any],
          var groups = plist["groups"] as? [[String: Any]] else { preconditionFailure("창 배치 저장 실패") }
    for invalid in [a, UUID()] {
        var damaged = plist
        groups[0]["previewTabID"] = invalid.uuidString
        damaged["groups"] = groups
        guard let data = try? PropertyListSerialization.data(fromPropertyList: damaged, format: .binary, options: 0)
        else { preconditionFailure("임시 탭 검사 데이터 생성 실패") }
        precondition((try? PropertyListDecoder().decode(PaneLayout.self, from: data)) == nil)
    }
}

private func checkLegacyPaneLayout() {
    struct PreviousTab: Encodable {
        let id = UUID()
        let tree: PaneTree
        let active: UUID
        let zoomed: UUID?
        let minimized: Set<UUID> = []
    }
    struct PreviousLayout: Encodable {
        let tabs: [PreviousTab]
        let selection: UUID
        let previewTabID: UUID
    }
    let a = UUID(), b = UUID(), c = UUID(), d = UUID(), e = UUID()
    let column = PaneCut(vertical: true)
    let rows = PaneTree.split(PaneCut(vertical: false), .leaf(a), .leaf(b))
    let selected = PreviousTab(tree: .split(column, rows, .leaf(c)), active: c, zoomed: c)
    let other = PreviousTab(tree: .leaf(d), active: d, zoomed: nil)
    let preview = PreviousTab(tree: .leaf(e), active: e, zoomed: nil)
    let old = PreviousLayout(tabs: [other, selected, preview], selection: selected.id, previewTabID: preview.id)
    let docs = [a: "A", b: "B", c: "A", d: "B", e: "C"]
    guard let data = try? PropertyListEncoder().encode(old),
          let legacy = try? PropertyListDecoder().decode(LegacyPaneLayout.self, from: data),
          let layout = legacy.migrate(documents: docs) else { preconditionFailure("기존 배치 변환 실패") }
    precondition(layout.activeTab?.id == c && layout.zoomed == layout.activePane)
    precondition(layout.activeGroup?.lastOpened == c)
    precondition(layout.tabIDs == [b, c, e] && layout.previewTabID == e)
    precondition(layout.tree?.id == column.id && layout.groups.count == 2 && layout.isValid)
    precondition(legacy.migrate(documents: [a: "A"]) == nil)
}

private func checkLegacyOverflow() {
    var documents = [UUID: String]()
    let tabs = (0..<PaneLayout.tabLimit).map { _ in
        let a = UUID(), b = UUID()
        documents[a] = a.uuidString
        documents[b] = b.uuidString
        return LegacyPaneLayout.Tab(id: UUID(), tree: .split(PaneCut(vertical: true), .leaf(a), .leaf(b)),
                                    active: b, zoomed: nil)
    }
    let selected = tabs.last!
    let legacy = LegacyPaneLayout(tabs: tabs, selection: selected.id, previewTabID: nil)
    guard let layout = legacy.migrate(documents: documents) else { preconditionFailure("이전 배치 한도 처리 실패") }
    precondition(layout.tabIDs.count == PaneLayout.tabLimit && layout.activeTab?.id == selected.active)
    precondition(layout.groups.count == 2 && layout.tabIDs.starts(with: selected.tree.leaves))
}
