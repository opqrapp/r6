import Foundation

@MainActor
@_cdecl("dp_service")
func desktopService(_ op: UInt64, _ id: UInt64, _ parent: UInt64,
                    _ bytes: UnsafePointer<UInt8>?, _ length: Int) -> UInt64 {
    let service = DesktopService.shared
    do {
        guard (0...SyncOperation.maxBytes).contains(length), bytes != nil || length == 0 else {
            throw SyncFailure.size
        }
        let data = bytes.map { Data(bytes: $0, count: length) } ?? Data()
        service.result = try service.execute(op, id: id, parent: parent, data: data)
        return 1
    } catch {
        service.result = Data(error.localizedDescription.utf8)
        return 0
    }
}

@MainActor
@_cdecl("dp_result")
func desktopResult(_ bytes: UnsafeMutablePointer<UInt8>?, _ length: Int) -> UInt64 {
    let result = DesktopService.shared.result
    if let bytes, result.count <= length { result.copyBytes(to: bytes, count: result.count) }
    return UInt64(result.count)
}

extension DesktopService {
    func decoded(_ data: Data) throws -> String {
        guard let text = String(data: data, encoding: .utf8) else { throw CocoaError(.fileReadInapplicableStringEncoding) }
        return text
    }

    func execute(_ op: UInt64, id: UInt64, parent: UInt64, data: Data) throws -> Data {
        #if !R6_RELEASE
        if FindExampleHost.requested {
            switch op {
            case 630:
                guard exampleHost != nil else { throw WorkspaceStoreError.invalidEntry }
                return try FindExampleHost.settings()
            case 23, 24, 28: return Data()
            case 69: return Data("[]".utf8)
            case 1...8, 10, 11, 13, 14, 17, 19...21, 30, 31, 33...36, 40, 41, 43...45,
                 50...53, 625, 627, 628, 640...642, 652...655: break
            default: throw WorkspaceIssue("검색 예시는 별도의 로컬 공간만 사용합니다.")
            }
        }
        #endif
        switch op {
        case 1:
            try start()
            return try catalog()
        case 2, 17:
            if let space = try backgroundSpace(for: id) { return try reloadBackground(space, id: id) }
            return try openDocument(id, reload: op == 17)
        case 3: try writeDocument(id, data: data, row: nil, background: false)
        case 652, 653: try writeDocument(id, data: data, row: parent, background: op == 653)
        case 654: return try collectAutosave(id, wait: parent == 1)
        case 655: try writeDocument(id, data: data, row: nil, background: true)
        case 4...9, 12: return try modify(op, id: id, parent: parent, data: data)
        case 10: return try fileCopy(id)
        case 11: return try catalog(query: decoded(data))
        case 13: return try state()
        case 14: stop()
        case 15, 16: try syncCommand(retry: op == 16)
        case 18: cancelLogin()
        case 29:
            try checkAccount(decoded(data))
            try logout()
        case 287: return try saveDisplayName(data)
        case 288:
            try checkAccount(decoded(data))
            if let library { portrait.update(library, service: self) }
        case 19: try updateOpenDocuments(JSONDecoder().decode([UInt64].self, from: data))
        case 37, 38:
            guard let file = Standalone.openFiles[id] else { throw CocoaError(.fileNoSuchFile) }
            return try file.perform(op, data: data)
        case 39, 625:
            guard let offset = Int(exactly: parent), offset > 0, offset < data.count else {
                throw CocoaError(.fileWriteInvalidFileName)
            }
            let name = data.prefix(offset)
            let body = Data(data.dropFirst(offset))
            if op == 39 {
                guard let file = Standalone.openFiles[id] else { throw CocoaError(.fileNoSuchFile) }
                return try file.saveAs(decoded(name), data: body)
            }
            let folder = try entry(id).parent.map(number) ?? 0
            return try modify(8, id: id, parent: folder, data: name, copy: body)
        case 30...36: return try links(op, id: id, parent: parent, data: data)
        case 45: updateEditing(try JSONDecoder().decode([UInt64].self, from: data))
        case 40...44: return try shortcuts.perform(op, id: id, parent: parent, data: data)
        case 50...52: return try desktopFind(op, window: id, argument: parent, data: data)
        case 53: return try previewFind(id, ticket: parent, titleTicket: UInt64(decoded(data)))
        case 640...642: return try findPreviewControl(op, index: id, ticket: parent)
        case 643: return try recoveryFolder()
        case 644...646: return try spacePreview(op, space: id, window: parent)
        case 647: transfer = DesktopTransfer()
        case 648: return try keepPrivateDocument(id)
        case 649: return try draftClose.prepare(self, handle: id)
        case 650: try draftClose.answer(self, handle: id, token: decoded(data), confirmed: parent == 1)
        case 651: return try draftClose.poll()
        case 69...74: return try branchPins(op, document: id, row: parent)
        case 60: return try selectWorkspaceTab(id)
        case 67: return try ClipboardPicture.token(parent, id: id)
        case 68: return try attachmentToken(id, path: decoded(data))
        case 626: return try replaceFile(id, path: decoded(data))
        case 627, 628: return try explorerToken(id, file: parent, link: op == 628)
        case 61...66: return try explorerClipboard(op, destination: id, data: data)
        case 20...:
            _ = try requireStore()
            return try feature(op, id: id, parent: parent, data: data)
        default: throw WorkspaceStoreError.invalidEntry
        }
        return Data()
    }

    private var syncText: String {
        if let notice = privateSpace?.notice { return notice }
        return switch status {
        case nil: paused ? "일시 정지" : ""
        case .checking: "동기화 중"
        case .pending: "동기화 대기"
        case .synced: "동기화됨"
        case .offline: "오프라인"
        case .conflict: "동기화 충돌"
        case .stopped(let reason): reason
        }
    }

    private func state() throws -> Data {
        struct State: Encodable {
            let phase: String
            let portrait: UInt64
            let login: DesktopLogin.Prompt?
            let message: String
            let sync: String
            let unread: Int
            let invitations: Int
            let writable: Bool
            let changed: Bool
            let stale: [UInt64]
            let revisions: [String: Int64]
        }
        var revisions = [String: Int64]()
        var stale = [UInt64]()
        if phase == .ready {
            stale = try backgroundChanges()
            let entries = try requireStore().explorerEntries()
            let current = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0.revision) })
            for (uuid, document) in documents {
                let id = number(uuid)
                if current[uuid] != document.revision && autosave?.id != id { stale.append(id) }
                revisions[String(id)] = current[uuid]
            }
        }
        let state = State(phase: phase.rawValue, portrait: portrait.key, login: loginPrompt,
                          message: message, sync: syncText,
                          unread: phase == .ready ? discussions.unread : 0,
                          invitations: library?.offline == false ? library?.invitations.count ?? 0 : 0,
                          writable: (try? requireStore(write: true)) != nil,
                          changed: changed || !stale.isEmpty, stale: stale, revisions: revisions)
        return try JSONEncoder().encode(state)
    }
}

#if R6_BLOOD_TESTS
@MainActor
@_cdecl("test_init")
func desktopTestFixture() -> UInt64 {
    let service = DesktopService.shared
    let root = FileManager.default.temporaryDirectory
        .appending(component: "r6-service-" + UUID().uuidString, directoryHint: .isDirectory)
    do {
        guard Bundle.main.bundleIdentifier == nil, service.fixture == nil else { return 0 }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let store = try WorkspaceStore(url: root.appending(component: "fixture.r6workspace"), create: true)
        _ = try store.create(.document, name: "제목 없음", parent: nil)
        service.fixture = store
        service.bindDiscussions(to: store)
        return 1
    } catch {
        service.result = Data(error.localizedDescription.utf8)
        try? FileManager.default.removeItem(at: root)
        return 0
    }
}
#endif
