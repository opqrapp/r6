import AppKit

@MainActor
enum SyncDialog {
    case publish(String)
    case download(SyncBinding?)
    case replaceToken(SyncBinding)

    func prompt() throws -> SyncEndpoint? {
        let channel = AppChannel.current
        let profile = WorktreeProfile.current
        guard profile?.isSync != false else {
            throw WorkspaceIssue("이 워크트리는 로컬 전용입니다.")
        }
        let alert = NSAlert()
        let server = NSTextField(string: channel.server)
        server.isEditable = channel == .dev && profile == nil
        server.isSelectable = true
        let workspace = NSTextField()
        workspace.placeholderString = "동기화 설정에서 복사한 ID"
        let token = profile == nil ? NSSecureTextField() : nil
        let vmToken = channel.requiresVMToken ? NSSecureTextField() : nil
        var fields: [(String, NSTextField)] = [("서버 주소", server), ("워크스페이스 ID", workspace)]
        if let token {
            token.placeholderString = "서버에서 설정한 인증 토큰"
            fields.append(("r6 인증 토큰", token))
        }
        if let vmToken {
            vmToken.placeholderString = "이 서버의 8787 포트 전용 토큰"
            fields.append(("exe.dev VM 토큰", vmToken))
        }
        switch self {
        case .publish(let id):
            alert.messageText = "이 워크스페이스 동기화"
            alert.informativeText = "기존 문서와 첨부 파일을 모두 서버에 올립니다. 이후에는 이 창이 열려 있는 동안 변경 사항을 주고받습니다."
            workspace.stringValue = id
            fields.remove(at: 1)
            alert.addButton(withTitle: "동기화 시작")
        case .download(let binding):
            if profile != nil, let binding, binding.server != channel.server { throw SyncFailure.invalid }
            alert.messageText = "서버에서 워크스페이스 가져오기"
            alert.informativeText = "새 위치에 서버의 문서와 파일을 내려받고 동기화합니다. 기존 워크스페이스는 그대로 둡니다."
            server.stringValue = binding?.server ?? channel.server
            workspace.stringValue = binding?.workspace ?? ""
            alert.addButton(withTitle: "저장 위치 선택…")
        case .replaceToken(let binding):
            guard profile == nil else { throw SyncFailure.invalid }
            alert.messageText = "동기화 인증 토큰 설정"
            alert.informativeText = "기존 서버에 다시 연결합니다. 인증 토큰은 이 Mac의 키체인에 보관합니다."
            server.stringValue = binding.server
            workspace.stringValue = binding.workspace
            server.isEditable = false
            workspace.isEditable = false
            alert.addButton(withTitle: "연결")
        }
        alert.messageText = channel.name + " · " + alert.messageText
        alert.addButton(withTitle: "취소")
        if server.stringValue == channel.server && WorkkitSync.isAvailable {
            let action = alert.buttons[0].title
            alert.addButton(withTitle: "workkit으로 " + action)
        }
        alert.accessoryView = Self.form(fields)
        alert.window.initialFirstResponder = workspace.stringValue.isEmpty ? workspace : token
        let result = alert.runModal()
        let id = workspace.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if result == .alertThirdButtonReturn {
            return try WorkkitSync.endpoint(channel: channel, server: server.stringValue, workspace: id)
        }
        guard result == .alertFirstButtonReturn else { return nil }
        guard let secret = profile?.credentials?.token ?? token?.stringValue else { throw SyncFailure.authentication }
        return try SyncEndpoint(server: server.stringValue, workspace: id,
                                token: secret, vmToken: vmToken?.stringValue)
    }

    private static func form(_ fields: [(String, NSTextField)]) -> NSView {
        let rows: [[NSView]] = fields.map { label, field in
            field.setAccessibilityLabel(label)
            field.cell?.lineBreakMode = .byTruncatingMiddle
            field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            return [NSTextField(labelWithString: label), field]
        }
        let grid = NSGridView(views: rows)
        grid.column(at: 0).xPlacement = .trailing
        grid.column(at: 1).width = 326
        grid.rowSpacing = 10
        grid.frame.size = grid.fittingSize
        return grid
    }

    enum Action { case replaceToken, detach, download }

    static func settings(binding: SyncBinding, message: String, conflict: Bool) -> Action? {
        let alert = NSAlert()
        let channel = AppChannel.current
        alert.messageText = channel.name + " · 워크스페이스 동기화 설정"
        let worktree = WorktreeProfile.current != nil
        if worktree {
            alert.informativeText = message + "\n\n이 워크트리의 전용 서버와 동기화합니다. ‘서버판 따로 가져오기…’로 이 앱에서 다른 사본을 열 수 있습니다."
        } else {
            let fields = channel.requiresVMToken ? "아래 ID와 해당 기기의 인증 토큰을" : "아래 주소와 ID, 인증 토큰을"
            alert.informativeText = message + "\n\n다른 기기의 \(channel.name)에서 ‘파일 → 서버에서 워크스페이스 가져오기…’를 선택하고 \(fields) 입력하세요."
        }
        let server = NSTextField(string: binding.server)
        let workspace = NSTextField(string: binding.workspace)
        for field in [server, workspace] {
            field.isEditable = false
            field.isSelectable = true
        }
        alert.accessoryView = form([("서버 주소", server), ("워크스페이스 ID", workspace)])
        alert.addButton(withTitle: "닫기")
        alert.addButton(withTitle: worktree ? "서버판 따로 가져오기…" : "토큰 설정…")
        alert.addButton(withTitle: "연결 해제…")
        if conflict && !worktree { alert.addButton(withTitle: "서버판 따로 가져오기…") }
        alert.window.initialFirstResponder = workspace
        workspace.selectText(nil)
        switch alert.runModal() {
        case .alertSecondButtonReturn: return worktree ? .download : .replaceToken
        case .alertThirdButtonReturn: return .detach
        case .init(rawValue: NSApplication.ModalResponse.alertFirstButtonReturn.rawValue + 3): return .download
        default: return nil
        }
    }

    static func confirm(_ title: String, message: String, button: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "취소")
        alert.addButton(withTitle: button)
        return alert.runModal() == .alertSecondButtonReturn
    }
}
