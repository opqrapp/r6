import AppKit

@MainActor
enum SyncDialog {
    case publish(String)
    case download(SyncBinding?)
    case replaceToken(SyncBinding)

    func prompt() throws -> SyncEndpoint? {
        let alert = NSAlert()
        let server = NSTextField()
        server.placeholderString = "https://sync.example.com"
        let workspace = NSTextField()
        workspace.placeholderString = "다른 기기의 동기화 설정에서 복사한 ID"
        let token = NSSecureTextField()
        token.placeholderString = "서버에서 설정한 인증 토큰"
        var fields: [(String, NSTextField)] = [("서버 주소", server), ("워크스페이스 ID", workspace), ("인증 토큰", token)]
        switch self {
        case .publish(let id):
            alert.messageText = "이 워크스페이스 동기화"
            alert.informativeText = "기존 문서와 첨부 파일을 모두 서버에 올립니다. 이후에는 이 창이 열려 있는 동안 변경 사항을 주고받습니다."
            workspace.stringValue = id
            fields.remove(at: 1)
            alert.addButton(withTitle: "동기화 시작")
        case .download(let binding):
            alert.messageText = "서버에서 워크스페이스 가져오기"
            alert.informativeText = "새 위치에 서버의 문서와 파일을 내려받고 동기화합니다. 기존 워크스페이스는 그대로 둡니다."
            server.stringValue = binding?.server ?? ""
            workspace.stringValue = binding?.workspace ?? ""
            alert.addButton(withTitle: "저장 위치 선택…")
        case .replaceToken(let binding):
            alert.messageText = "동기화 인증 토큰 설정"
            alert.informativeText = "기존 서버에 다시 연결합니다. 인증 토큰은 이 Mac의 키체인에 보관합니다."
            server.stringValue = binding.server
            workspace.stringValue = binding.workspace
            server.isEditable = false
            workspace.isEditable = false
            alert.addButton(withTitle: "연결")
        }
        alert.addButton(withTitle: "취소")
        alert.accessoryView = Self.form(fields)
        alert.window.initialFirstResponder = server.stringValue.isEmpty ? server : token
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        return try SyncEndpoint(server: server.stringValue.trimmingCharacters(in: .whitespacesAndNewlines),
                                workspace: workspace.stringValue.trimmingCharacters(in: .whitespacesAndNewlines),
                                token: token.stringValue)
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
        alert.messageText = "워크스페이스 동기화 설정"
        alert.informativeText = message + "\n\n다른 기기에서 파일 메뉴의 ‘서버에서 워크스페이스 가져오기…’를 선택하고 아래 주소와 ID를 입력하세요."
        let server = NSTextField(string: binding.server)
        let workspace = NSTextField(string: binding.workspace)
        for field in [server, workspace] {
            field.isEditable = false
            field.isSelectable = true
        }
        alert.accessoryView = form([("서버 주소", server), ("워크스페이스 ID", workspace)])
        alert.addButton(withTitle: "닫기")
        alert.addButton(withTitle: "토큰 설정…")
        alert.addButton(withTitle: "연결 해제…")
        if conflict { alert.addButton(withTitle: "서버판 따로 가져오기…") }
        alert.window.initialFirstResponder = workspace
        workspace.selectText(nil)
        switch alert.runModal() {
        case .alertSecondButtonReturn: return .replaceToken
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
