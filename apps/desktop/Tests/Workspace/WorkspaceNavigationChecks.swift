import Foundation

@MainActor
func checkWorkspaceNavigation() throws {
    let suite = UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let files = FileManager.default
    let directory = files.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
    try files.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: directory) }
    let url = directory.appendingPathComponent("기록.r6workspace")
    let store = try WorkspaceStore(url: url, create: true)
    let navigation = WorkspaceNavigation(store: store, defaults: defaults)
    let folder = try store.create(.folder, name: "회의", parent: nil)
    let subfolder = try store.create(.folder, name: "출시", parent: folder.id)
    let parent = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "안건")])
    let child = WorkspaceRow(depth: 1, content: [.init(type: .text, text: "  견적 검토  ")])
    let first = try store.create(.document, name: "회의록", parent: subfolder.id, rows: [parent, child])
    let second = try store.create(.document, name: "회의록", parent: nil)
    let branch = SidebarTarget.branch(child.id)
    let document = SidebarTarget.document(first.id)
    navigation.toggle(branch)
    navigation.toggle(document)
    navigation.move(branch, to: 1)
    navigation.move(document, to: 2)
    precondition(navigation.pins == [document, branch])

    let reopened = try WorkspaceStore(url: url, create: false)
    let restored = WorkspaceNavigation(store: reopened, defaults: defaults)
    func destinations() throws -> [SidebarDestination] {
        try restored.destinations(entries: reopened.entries())
    }
    var pins = try destinations()
    precondition(pins.map(\.target) == [document, branch])
    precondition(pins.map(\.path) == ["회의  ›  출시", "회의  ›  출시  ›  회의록"])
    precondition(pins[1].title == "견적 검토")
    try store.update(first.id, name: "새 회의록", parent: folder.id)
    try store.transfer(row: parent.id, from: first.id, revision: first.revision,
                       to: second.id, targetRevision: second.revision, copy: true)
    pins = try destinations()
    precondition(pins.count == 2 && pins[1].documentID == first.id && pins[1].path == "회의  ›  새 회의록")
    try store.transfer(row: parent.id, from: first.id, revision: first.revision,
                       to: second.id, targetRevision: store.load(second.id).revision, copy: false)
    pins = try destinations()
    precondition(pins[1].documentID == second.id && pins[1].path == "회의록")
    let moved = try store.load(second.id)
    _ = try store.save(second.id, revision: moved.revision, rows: moved.rows.filter { $0.id != child.id })
    pins = try destinations()
    // The earlier copy still has the same title. Never use it to replace a missing target.
    precondition(pins[1].documentID == nil && pins[1].title == "대상 없음")
    restored.toggle(branch)
    precondition(restored.pins == [document])

    // A broken row cannot prevent other pinned destinations from loading.
    restored.toggle(.branch(parent.id))
    try store.db.run("UPDATE rows SET content='[' WHERE id=?", [parent.id])
    pins = try destinations()
    precondition(pins[0].documentID == first.id && pins[1].documentID == nil)
    let other = try WorkspaceStore(url: directory.appendingPathComponent("다른.r6workspace"), create: true)
    let separate = WorkspaceNavigation(store: other, defaults: defaults)
    precondition(separate.pins.isEmpty)
    let attachment = WorkspacePart(type: .image, name: "스케치.png", caption: "스케치")
    precondition(WorkspaceRow(depth: 0, content: [attachment]).navigationTitle == "스케치")
    precondition(WorkspaceStore.blankRow().navigationTitle == "빈 행")
    print("워크스페이스별 즐겨찾기와 가지 이동·복사·삭제 통과")
}
