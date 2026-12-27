import AppKit

/// One sheet stays bound to the account, workspace and document that opened it.
@MainActor
final class SharingPanel: NSObject, NSTextFieldDelegate {
    private let api: AccountAPI
    private let workspace: String
    private let name: String
    private let document: WorkspaceEntry?
    private let access: CollaborationAccess
    private let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 518, height: 434),
                                styleMask: .titled, backing: .buffered, defer: false)
    private let title = NSTextField(labelWithString: "")
    private let links = NSPopUpButton(frame: .zero, pullsDown: true)
    private let link: DocumentLink?
    private let scope = NSSegmentedControl(labels: ["이 문서만", "워크스페이스 전체"], trackingMode: .selectOne,
                                            target: nil, action: nil)
    private let info = NSTextField(wrappingLabelWithString: "")
    private let email = NSTextField()
    private let permission = NSPopUpButton()
    private let invite = WorkspacePrimaryButton()
    private let leave = WorkspaceButton("공유 나가기…")
    var onLeave: (() -> Void)?
    private let status = NSTextField(wrappingLabelWithString: "")
    private let roster = MemberListView()
    private let refresh = WorkspaceButton()
    private var task: Task<Void, Never>?
    private var canShare: Bool { access.role == .owner }
    private var sharedDocument: Bool { scope.selectedSegment == 0 }
    private var target: ShareScope {
        ShareScope(workspace: workspace, document: sharedDocument && access.documentID == nil ? document?.id : nil)
    }

    init(api: AccountAPI, workspace: String, name: String, document: WorkspaceEntry?,
         access: CollaborationAccess, link: DocumentLink?) {
        self.api = api
        self.workspace = workspace
        self.name = name
        self.document = document
        self.access = access
        self.link = link
        super.init()
        setUp()
    }

    private func setUp() {
        guard let content = panel.contentView else { return }
        panel.title = "공유하기"
        panel.isReleasedWhenClosed = false
        func place(_ view: NSView, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) {
            view.frame = NSRect(x: x, y: y, width: w, height: h)
            content.addSubview(view)
        }
        title.font = .r6Font(ofSize: 17, weight: .semibold)
        title.lineBreakMode = .byTruncatingMiddle
        place(title, 22, 391, 352, 25)
        links.font = .r6Font()
        links.addItems(withTitles: ["링크 복사", "문서 링크 복사", "현재 행 링크 복사"])
        links.item(at: 0)?.image = NSImage(systemSymbolName: "link", accessibilityDescription: nil)
        links.autoenablesItems = false
        links.item(at: 2)?.isEnabled = link?.row != nil
        links.toolTip = "이 문서에 접근할 수 있는 계정만 링크를 열 수 있습니다."
        links.target = self
        links.action = #selector(copyLink)
        place(links, 380, 390, 120, 28)
        scope.font = .r6Font()
        scope.selectedSegment = document == nil ? 1 : 0
        scope.target = self
        scope.action = #selector(reload)
        scope.setAccessibilityLabel("공유 범위")
        scope.setEnabled(document != nil, forSegment: 0)
        scope.setEnabled(access.documentID == nil, forSegment: 1)
        place(scope, 19, 353, 480, 30)
        info.font = .r6Font(ofSize: 12)
        info.textColor = .secondaryLabelColor
        place(info, 23, 305, 472, 42)
        if canShare {
            email.font = .r6Font()
            email.delegate = self
            email.placeholderString = "\(AppChannel.productName)에 로그인한 계정의 이메일"
            email.setAccessibilityLabel("초대할 이메일")
            email.bezelStyle = .roundedBezel
            place(email, 20, 270, 286, 25)
            permission.font = .r6Font()
            permission.addItems(withTitles: [CollaborationRole.viewer.title, CollaborationRole.editor.title])
            permission.setAccessibilityLabel("초대 권한")
            place(permission, 309, 269, 110, 28)
            invite.title = "초대"
            invite.font = .r6Font(ofSize: 13, weight: .medium)
            invite.target = self
            invite.action = #selector(add)
            invite.isBordered = false
            place(invite, 424, 269, 76, 29)
            panel.initialFirstResponder = email
        }
        let heading = NSTextField(labelWithString: "액세스 권한이 있는 사람")
        heading.font = .r6Font(ofSize: 13, weight: .semibold)
        let top: CGFloat = canShare ? 234 : 272
        place(heading, 23, top, 410, 20)
        refresh.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: "새로 고침")
        refresh.toolTip = "참여자 새로 고침"
        refresh.action = #selector(reload)
        refresh.target = self
        refresh.isBordered = false
        place(refresh, 466, top - 2, 28, 26)
        roster.onChange = { [weak self] member, role in self?.change(member, to: role) }
        place(roster, 20, 68, 478, top - 76)
        status.font = .r6Font(ofSize: 12)
        if access.isDirectShare {
            leave.target = self
            leave.action = #selector(leaveShare)
            leave.contentTintColor = .systemRed
            leave.isBordered = false
            place(leave, 17, 17, 100, 28)
            place(status, 129, 10, 264, 48)
        } else {
            place(status, 23, 10, 365, 48)
        }
        let done = WorkspaceButton("완료", target: self, action: #selector(close))
        done.bezelStyle = .rounded
        done.keyEquivalent = "\u{1b}"
        place(done, 408, 16, 92, 30)
    }

    func present(in window: NSWindow, colors: [String: NSColor]) {
        roster.colors = colors
        window.beginSheet(panel) { [weak self] _ in self?.task?.cancel() }
        reload()
    }

    @objc func close() {
        task?.cancel()
        task = nil
        if let sheet = panel.attachedSheet { panel.endSheet(sheet, returnCode: .cancel) }
        panel.sheetParent?.endSheet(panel)
        panel.orderOut(nil)
    }

    func controlTextDidChange(_ obj: Notification) { enableControls() }

    @objc private func copyLink() {
        guard let link, sharedDocument else { return }
        let row = links.indexOfSelectedItem == 2 ? link.row : nil
        let copied = DocumentLink(document: link.document, key: link.key, row: row)?.copy() == true
        status.textColor = copied ? .secondaryLabelColor : .systemRed
        status.stringValue = copied
            ? "링크를 복사했습니다. 초대받은 계정만 열 수 있습니다."
            : "링크를 복사할 수 없습니다."
    }

    private func enableControls() {
        let ready = task == nil
        links.isHidden = !sharedDocument || link == nil
        title.frame.size.width = links.isHidden ? 474 : 352
        links.isEnabled = ready && !roster.members.isEmpty
        scope.isEnabled = ready
        scope.setEnabled(ready && document != nil, forSegment: 0)
        scope.setEnabled(ready && access.documentID == nil, forSegment: 1)
        leave.isEnabled = ready
        refresh.isEnabled = ready
        email.isEnabled = ready
        permission.isEnabled = ready
        invite.isEnabled = ready && !email.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        roster.editable = ready && canShare
    }

    @objc private func reload() {
        title.stringValue = sharedDocument ? (document?.name ?? name) : name
        title.toolTip = title.stringValue
        info.stringValue = sharedDocument
            ? "현재 문서와 직접 첨부한 파일을 공유합니다. 다른 문서와 링크된 파일은 포함되지 않습니다."
            : "이 공간의 모든 문서와 파일, 이전 기록과 앞으로 추가될 항목을 공유합니다. 이 권한이 개별 문서 권한을 대체합니다."
        roster.show([], current: api.userID)
        perform { api, target in
            // A new document may be waiting for its first upload.
            do { return try await api.members(in: target) }
            catch AccountError.notFound {
                try await Task.sleep(for: .milliseconds(800))
                do { return try await api.members(in: target) }
                catch AccountError.notFound {
                    throw WorkspaceIssue("공유할 항목을 찾을 수 없습니다. 동기화가 끝나면 새로 고침을 누르세요.")
                }
            }
        }
    }

    @objc private func add() {
        guard canShare, task == nil else { return }
        let address = email.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let role: CollaborationRole = permission.indexOfSelectedItem == 0 ? .viewer : .editor
        if roster.members.contains(where: { $0.email.caseInsensitiveCompare(address) == .orderedSame }) {
            status.textColor = .systemRed
            status.stringValue = "이미 권한이 있는 계정입니다. 아래 목록에서 권한을 변경하세요."
            return
        }
        if !sharedDocument {
            let alert = NSAlert()
            alert.messageText = "워크스페이스 전체를 공유할까요?"
            alert.informativeText = "‘\(name)’의 모든 내용과 과거 기록을 \(address) 계정에 ‘\(role.title)’ 권한으로 공유합니다."
            alert.addButton(withTitle: "취소")
            alert.addButton(withTitle: "전체 공유")
            alert.beginSheetModal(for: panel) { [weak self] answer in
                if answer == .alertSecondButtonReturn { self?.grant(address, role) }
            }
        } else {
            grant(address, role)
        }
    }

    private func grant(_ email: String, _ role: CollaborationRole) {
        perform(success: "공유했습니다. 상대방이 탐색기를 새로 고치면 확인할 수 있습니다.") { api, target in
            try await api.share(target, with: email, as: role)
        }
    }

    @objc private func leaveShare() {
        guard access.isDirectShare, task == nil else { return }
        let alert = NSAlert()
        let space = access.documentID == nil
        alert.messageText = space ? "‘\(name)’ 워크스페이스에서 나갈까요?" : "이 문서의 공유에서 나갈까요?"
        let scope = space ? "이 공간의 모든 문서와 파일" : "이 문서"
        alert.informativeText = "\(scope)에 더 이상 접근할 수 없습니다. 미전송 편집은 이 Mac에 남습니다. 다시 참여하려면 소유자가 초대해야 합니다."
        alert.addButton(withTitle: "취소")
        alert.addButton(withTitle: "나가기").hasDestructiveAction = true
        alert.beginSheetModal(for: panel) { [weak self] answer in
            guard answer == .alertSecondButtonReturn, let self else { return }
            task = Task { [weak self, api, workspace] in
                do {
                    try await api.leaveShare(workspace)
                    guard !Task.isCancelled else { return }
                    self?.close()
                    self?.onLeave?()
                } catch {
                    guard let self, !Task.isCancelled else { return }
                    self.task = nil
                    status.textColor = .systemRed
                    status.stringValue = error.localizedDescription
                    enableControls()
                }
            }
            enableControls()
        }
    }

    private func change(_ member: ShareMember, to role: CollaborationRole?) {
        guard canShare, !member.readOnly, task == nil else { return }
        if let role {
            perform(success: "접근 권한을 변경했습니다.") { api, target in
                try await api.share(target, with: member.email, as: role, existing: member.userID)
            }
            return
        }
        let alert = NSAlert()
        alert.messageText = "접근 권한을 삭제할까요?"
        let account = member.accountLabel(in: roster.members)
        alert.informativeText = "\(account) 계정과 ‘\(title.stringValue)’ 공유를 중단합니다. 이미 받은 사본은 회수할 수 없습니다."
        alert.addButton(withTitle: "취소")
        alert.addButton(withTitle: "권한 삭제").hasDestructiveAction = true
        alert.beginSheetModal(for: panel) { [weak self] answer in
            guard answer == .alertSecondButtonReturn else { return }
            self?.perform(success: "공유를 중단했습니다.") { api, target in
                try await api.remove(member, from: target)
            }
        }
    }

    private func perform(success: String? = nil,
                         _ request: @escaping @Sendable (AccountAPI, ShareScope) async throws -> [ShareMember]) {
        guard task == nil else { return }
        status.textColor = .secondaryLabelColor
        status.stringValue = "확인 중…"
        task = Task { [weak self, api, target] in
            do {
                let members = try await request(api, target)
                guard let self, !Task.isCancelled else { return }
                roster.show(members, current: api.userID, document: sharedDocument)
                if success != nil { email.stringValue = "" }
                if canShare {
                    status.stringValue = success ?? "초대하면 상대방의 \(AppChannel.productName)에 표시됩니다. 이메일은 발송되지 않습니다."
                } else if access.inherited == true {
                    status.stringValue = "조직 멤버로 이 워크스페이스를 편집할 수 있습니다."
                } else {
                    status.stringValue = "내 권한 · " + access.role.title
                }
            } catch {
                guard let self, !Task.isCancelled else { return }
                status.textColor = .systemRed
                status.stringValue = error.localizedDescription
            }
            self?.task = nil
            self?.enableControls()
        }
        enableControls()
    }
}
