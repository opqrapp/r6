import AppKit

extension PublicationPopover {
    func button(_ title: String, _ action: Selector, primary: Bool = false, destructive: Bool = false) -> NSButton {
        let control = WorkspaceButton(title, target: self, action: action)
        control.bezelStyle = .rounded
        if primary { control.bezelColor = .controlAccentColor }
        if destructive { control.hasDestructiveAction = true }
        return control
    }

    private var cancel: NSButton { button("취소", #selector(cancelOperation(_:))) }
    private var back: NSButton { button("뒤로", #selector(cancelOperation(_:))) }
    private var reload: NSButton { button("다시 확인", #selector(load)) }

    func renderBusy(_ title: String) {
        card.start(wide: false)
        card.note(target.workspaceName)
        card.heading(target.name)
        card.note(title)
        resize(focus: nil)
    }

    func render(focus: NSView? = nil, action: Selector? = nil) {
        let wide = page == .review || page == .changes || page == .full
        card.start(wide: wide)
        card.note(target.workspaceName)
        card.heading(review?.current.title ?? target.name)
        if let message { card.note(message, color: .controlAccentColor) }
        if let warning { card.note(warning, color: .systemRed) }
        switch page {
        case .loading: card.note("게시 상태를 확인하고 있습니다…")
        case .retry: card.actions(button("닫기", #selector(cancelOperation(_:))), reload)
        case .create, .settings: form()
        case .review, .changes, .full: previewPage()
        case .manage: management()
        case .stop:
            card.note("이 문서의 게시를 중단할까요?", color: .labelColor)
            if let url = state?.url { address(url) }
            if let review, let posted = review.posted, posted.title != review.current.title {
                card.note("게시본 제목 · " + posted.title)
            }
            card.note("기존 링크로 문서와 첨부를 다시 열 수 없습니다. 이미 받은 사본은 회수되지 않습니다.")
            card.note("원본과 기존 공유 권한은 유지됩니다.")
            card.actions(cancel, button("게시 중단", #selector(submit), destructive: true))
        case .confirmSettings:
            if options.removing {
                card.note("기존 링크를 받은 누구나 암호 없이 열 수 있게 됩니다.", color: .systemRed)
            } else {
                card.note(options.access, color: .labelColor)
            }
            card.note(options.deadline)
            card.note("게시 링크와 게시한 내용은 그대로 유지됩니다.")
            let title = options.removing ? "암호 해제" : "설정 저장"
            card.actions(back, button(title, #selector(submit), primary: !options.removing, destructive: options.removing))
        case .ended:
            card.note("게시가 종료되었습니다. 이전 링크는 더 이상 열리지 않습니다.")
            card.actions(button("닫기", #selector(cancelOperation(_:))), button("새 링크로 게시…", #selector(load)))
        }
        let next = action.flatMap { selector in
            card.subviews.compactMap { $0 as? NSButton }.first { $0.action == selector }
        }
        resize(focus: focus ?? next)
    }

    private func form() {
        var title = "변경 확인"
        if page == .create, let current = review?.current {
            card.note("웹에 게시 · \(current.scope)", color: .labelColor)
            if target.isPersonal { card.note("개인 문서의 원본은 계속 나만 볼 수 있어요.") }
            if hiddenCount > 0 {
                card.note("현재 보이지 않는 \(hiddenCount)행도 게시됩니다.", color: .systemOrange)
            }
            if !current.files.isEmpty {
                card.note("독자가 첨부 원본을 내려받을 수 있습니다.", color: .systemOrange)
            }
            card.note("댓글과 내부 링크 대상은 제외합니다. 이후 수정은 직접 갱신할 때 반영됩니다.")
            title = "전체 \(current.rows.count)행 확인"
        } else {
            card.note("암호 및 게시 기간 변경 · 게시한 내용은 유지됩니다.")
        }
        card.rule()
        options.draw(in: card)
        card.actions(cancel, button(title, #selector(preview), primary: true))
    }

    private func address(_ url: URL) {
        let field = NSTextField.r6Label(url.absoluteString)
        field.lineBreakMode = .byTruncatingMiddle
        field.isSelectable = true
        field.toolTip = field.stringValue
        field.setAccessibilityLabel("게시 주소")
        card.add(field, height: 20)
    }

    private func management() {
        guard let state, let url = state.url else { return }
        let access = state.locked ? "암호 필요" : "암호 없음"
        card.note(access + " · " + PublicationOptions.deadline(state.expiresAt), color: .controlAccentColor)
        address(url)
        card.actions(button("게시본 보기", #selector(openLink)), button("링크 복사", #selector(copyLink), primary: true))
        card.rule()
        if let posted = review?.posted {
            card.note("게시본 · \(posted.scope)")
            if review?.changed == true {
                card.note(review?.removedFiles ?? "원본이 변경되었습니다. 게시본은 아직 그대로입니다.", color: .systemOrange)
                card.actions(button("변경 내용 확인", #selector(changes)))
            }
        } else {
            card.actions(reload)
        }
        card.actions(button("게시 중단…", #selector(stop), destructive: true), button("암호 및 기간 변경", #selector(settings)))
    }

    private func previewPage() {
        guard let review else { return }
        let changes = review.changes.isEmpty ? "제목 변경" : "변경 \(review.changes.count)행"
        let summary = page == .changes ? changes : "게시 전 미리보기"
        card.note(summary + " · " + review.current.scope, color: .labelColor)
        if !review.current.files.isEmpty {
            card.note("첨부 이름을 누르면 독자가 받을 원본을 확인할 수 있습니다.")
        }
        drawPreview(review, changesOnly: page == .changes)
        if page == .review {
            card.note(options.access + "  " + options.deadline)
            card.actions(back, button("문서 전체 게시", #selector(submit), primary: true))
        } else {
            card.note("기존 링크와 암호, 종료 시각은 유지됩니다.")
            let apply = button("변경 내용 게시", #selector(submit), primary: true)
            if page == .changes { card.actions(cancel, button("문서 전체 보기", #selector(full)), apply) }
            else { card.actions(back, apply) }
        }
    }
}
