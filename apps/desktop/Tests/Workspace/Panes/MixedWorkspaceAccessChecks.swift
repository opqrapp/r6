import AppKit

@MainActor
func checkMixedWorkspaceAccess() throws {
    let files = FileManager.default
    let directory = files.temporaryDirectory.appending(component: UUID().uuidString)
    try files.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: directory) }
    let personal = try WorkspaceStore(url: directory.appending(component: "개인"), create: true)
    let team = try WorkspaceStore(url: directory.appending(component: "팀"), create: true)
    defer {
        clearNavigationHistory(personal)
        clearNavigationHistory(team)
    }
    let note = try personal.create(.document, name: "개인 메모", parent: nil)
    let source = try team.create(.document, name: "참고 자료", parent: nil)
    let owner = WorkspaceWindow(store: personal)
    defer { owner.close() }
    try owner.start()
    try owner.openDocument(note.id)
    let initial = owner.paneLayout
    let original = owner.editor!
    let foreign = PaneWorkspace(store: team)
    foreign.remoteID = team.id
    foreign.updateAccess(CollaborationAccess(role: .viewer, documentID: source.id))
    try owner.openDocument(source.id, in: foreign, preview: true)
    let preview = owner.paneLayout.previewTabID!
    precondition(!owner.canEdit && !owner.editor!.isEditable && original.isEditable)
    owner.activateTab(initial.activeTab!.id)
    let before = owner.paneLayout
    do {
        try owner.openDocument(UUID().uuidString, in: foreign, preview: true)
        preconditionFailure("없는 문서가 임시 탭을 교체했습니다.")
    } catch is WorkspaceIssue {}
    precondition(owner.paneLayout == before && owner.editor === original && owner.canEdit)

    // Refresh a hidden document without touching the selected workspace or promoting its preview.
    let snapshot = try team.load(source.id)
    var rows = snapshot.rows
    rows[0].content = [.init(type: .text, text: "동료가 수정한 내용")]
    _ = try team.save(source.id, revision: snapshot.revision, rows: rows)
    try foreign.refreshRemote([source.id])
    let updated = owner.panes.contents[preview]!.editor
    precondition(updated.string == "동료가 수정한 내용" && !updated.isEditable)
    precondition(owner.paneLayout == before && owner.editor === original)
    foreign.updateAccess(CollaborationAccess(role: .editor, documentID: source.id))
    precondition(updated.isEditable && original.isEditable)
    owner.activateTab(preview)
    precondition(owner.canEdit && !owner.canOrganize)
    precondition(owner.removeWorkspaceTabs([team.id]))
    precondition(owner.paneLayout == initial && owner.editor === original && owner.canOrganize)
    precondition(foreign.windows.isEmpty && owner.openSpaces.count == 1)
    print("다른 공간 문서 열기 실패, 숨은 탭 원격 변경과 권한 변경·회수 격리 통과")
}
