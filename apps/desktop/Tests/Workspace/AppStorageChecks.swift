import Foundation

private func rejectSharedPath(_ action: () throws -> Void, line: UInt = #line) throws {
    do {
        try action()
        preconditionFailure("다른 앱의 파일을 허용했습니다 (\(line))")
    } catch is WorkspaceIssue {}
}

@MainActor
func checkAppStorage(in support: URL) throws {
    let worktree = AppChannel.dev.bundleIdentifier + "." + UUID().uuidString
    let ids = AppChannel.allCases.map(\.bundleIdentifier) + [worktree, worktree + ".sync"]
    let apps = ids.map { AppStorage(applicationSupport: support, id: $0) }
    let external = support.appending(component: "외부.r6workspace")
    for (id, app) in zip(ids, apps) {
        let workspaces = try app.directory(.workspaces)
        let outlines = try app.directory(.outlines)
        let package = workspaces.appending(component: "신규.r6workspace")
        let file = outlines.appending(component: "신규.r6")
        let legacy = try app.directory().appending(component: "구형.r6workspace")
        guard try app.check(package, in: .workspaces), try app.check(file, in: .outlines) else {
            throw SyncFailure.invalid
        }
        if WorktreeProfile.mode(for: id) == nil {
            try app.check(legacy, in: .workspaces)
            try app.check(external, in: .workspaces)
        } else {
            try rejectSharedPath { try app.check(legacy, in: .workspaces) }
            try rejectSharedPath { try app.check(external, in: .workspaces) }
        }
        for (otherID, other) in zip(ids, apps) where otherID != id {
            try rejectSharedPath { try other.check(package, in: .workspaces) }
            try rejectSharedPath { try other.check(legacy, in: .workspaces) }
            try rejectSharedPath { try other.check(file, in: .outlines) }
        }
    }

    let dev = AppStorage(applicationSupport: support)
    let beta = AppStorage(applicationSupport: support, id: AppChannel.beta.bundleIdentifier)
    let files = FileManager.default
    let alias = support.appending(component: "바로가기")
    try files.createSymbolicLink(at: alias, withDestinationURL: beta.directory(.workspaces))
    let target = alias.appending(component: "외부.r6workspace")
    try rejectSharedPath { try dev.check(target, in: .workspaces) }
    try rejectSharedPath { _ = try AppStorage.prepare(target) }
    precondition(!files.fileExists(atPath: target.path))
    let mixed = support.appending(path: "COM.OPQRAPP.R6.BETA/Workspaces/외부.r6workspace")
    try rejectSharedPath { try dev.check(mixed, in: .workspaces) }
    let linked = support.appending(component: "바로가기.r6")
    let original = try beta.directory(.outlines).appending(component: "원본.r6")
    try Data("원본".utf8).write(to: original)
    try files.createSymbolicLink(at: linked, withDestinationURL: original)
    try rejectSharedPath { try dev.check(linked, in: .outlines) }
    let hardlink = support.appending(component: "하드 링크.r6")
    try files.linkItem(at: original, to: hardlink)
    try rejectSharedPath { try dev.check(hardlink, in: .outlines) }
    try checkSavedLocations(support: support, foreign: beta.directory(.workspaces))
    print("개발·베타·정식·워크트리 전용 폴더와 구형 사본, 링크, 등록 대기 목록 보존 통과")
}

@MainActor
private func checkSavedLocations(support: URL, foreign: URL) throws {
    let files = FileManager.default
    let org = AccountOrganization(id: UUID().uuidString, name: "개인", role: "admin")
    let profile = AccountProfile(userID: UUID().uuidString, email: "test@example.invalid",
                                 personalOrganizationID: org.id, organizations: [org])
    let api = AccountAPI(server: AppChannel.dev.server, userID: profile.userID, sessionToken: "test")
    func load() throws -> WorkspaceLibrary {
        try WorkspaceLibrary(api: api, profile: profile, offline: true, applicationSupport: support)
    }
    let local = try load().destination("기존")
    try files.createDirectory(at: local, withIntermediateDirectories: false)
    let index = local.deletingLastPathComponent().deletingLastPathComponent().appending(component: "copies.json")
    func pending(_ path: String) -> WorkspaceCopy {
        WorkspaceCopy(name: "초안", path: path, localID: UUID().uuidString,
                      organizationID: org.id, requestID: UUID().uuidString)
    }
    let visible = pending(local.path)
    let hidden = pending(foreign.appending(component: "기존.r6workspace").path)
    try files.createDirectory(at: hidden.url, withIntermediateDirectories: false)
    try JSONEncoder().encode([hidden, visible]).write(to: index)
    let restored = try load()
    precondition(restored.copies == [visible])
    try rejectSharedPath { try restored.remember(hidden) }
    try restored.remember(visible)
    let saved = try JSONDecoder().decode([WorkspaceCopy].self, from: Data(contentsOf: index))
    precondition(saved == [visible, hidden])
    let moved = foreign.appending(component: "다른 목록")
    try files.moveItem(at: index, to: moved)
    try files.createSymbolicLink(at: index, withDestinationURL: moved)
    try rejectSharedPath { _ = try load() }
    try rejectSharedPath { try restored.remember(visible) }
}
