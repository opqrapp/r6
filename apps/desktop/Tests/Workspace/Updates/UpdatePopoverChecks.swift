import AppKit

@MainActor
func checkUpdatePopover() {
    let session = UpdateSession()
    let version = UpdateVersion(number: "0.1.4", build: "101", channel: "beta")
    let button = WorkspaceUpdateButton(session: session)
    let other = WorkspaceUpdateButton(session: session)
    precondition(button.isHidden && other.isHidden)

    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 630, height: 340),
                          styleMask: .titled, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    let editor = NSTextView(frame: NSRect(x: 0, y: 40, width: 600, height: 240))
    editor.string = "이번 주 회의록 정리"
    let selection = (editor.string as NSString).range(of: "회의록")
    window.contentView?.addSubview(editor)
    window.contentView?.addSubview(button)
    window.center()
    window.alphaValue = 0
    window.ignoresMouseEvents = true
    window.orderBack(nil)
    window.makeFirstResponder(editor)
    editor.setSelectedRange(selection)

    session.found(version, stage: .available) { precondition($0 == .dismiss) }
    button.frame = NSRect(x: 400, y: 3, width: 25, height: 22)
    button.layoutSubtreeIfNeeded()
    precondition(button.imagePosition == .imageOnly && button.image != nil)
    precondition(!button.isHidden && button.accessibilityLabel()?.contains(version.label) == true)
    button.frame.size = button.intrinsicContentSize
    precondition(button.present() && button.imagePosition == .imageLeading)
    let initial = button.popover.contentViewController as! UpdatePopoverContent
    initial.cancelOperation(nil)
    precondition(!button.popover.isShown && session.phase == .available)
    precondition(window.firstResponder === editor && editor.selectedRange() == selection)

    precondition(button.present())
    let content = button.popover.contentViewController as! UpdatePopoverContent
    session.check = { true }
    content.download.performClick(nil)
    precondition(session.phase == .checking && content.restart.isHidden)
    session.found(version, stage: .available) { precondition($0 == .install) }
    var cancelled = false
    session.beginDownload { cancelled = true }
    precondition(content.progress.isIndeterminate && !content.cancel.isHidden)
    session.expect(100)
    session.receive(42)
    precondition(!content.progress.isIndeterminate && content.progress.doubleValue == 0.42)
    precondition(button.title == session.percentLabel && button.title == other.title)
    content.later.performClick(nil)
    precondition(!button.popover.isShown && session.phase == .downloading && !cancelled)
    let caret = NSRange(location: 0, length: 0)
    editor.setSelectedRange(caret)
    session.prepare()
    var approved = false
    session.ready { approved = $0 == .install }
    precondition(!approved && !button.popover.isShown && button.title == "재시작 대기")
    precondition(window.firstResponder === editor && editor.selectedRange() == caret)
    precondition(button.present())
    let ready = button.popover.contentViewController as! UpdatePopoverContent
    precondition(ready.download.isHidden && ready.cancel.isHidden && !ready.restart.isHidden)
    precondition(ready.restart.keyEquivalent.isEmpty && !ready.later.frame.intersects(ready.restart.frame))
    session.restartIssue = { "댓글 초안을 확인하세요." }
    ready.restart.performClick(nil)
    precondition(session.phase == .blocked && !approved)
    session.restartIssue = nil
    ready.restart.performClick(nil)
    precondition(approved && session.phase == .restarting && !button.isEnabled)
    session.reset()
    precondition(!button.popover.isShown && button.isHidden && other.isHidden)

    session.found(version, stage: .available) { _ in }
    session.beginDownload { cancelled = true }
    precondition(button.present())
    let transfer = button.popover.contentViewController as! UpdatePopoverContent
    transfer.cancel.performClick(nil)
    precondition(cancelled && session.phase == .available && !button.popover.isShown)
    // A cached update can switch buttons immediately, without another download.
    session.found(version, stage: .downloaded) { precondition($0 == .install) }
    precondition(button.present())
    let cached = button.popover.contentViewController as! UpdatePopoverContent
    precondition(cached.download.title == "설치 준비" && cached.restart.isHidden)
    cached.download.performClick(nil)
    precondition(session.phase == .preparing && cached.download.isHidden)
    var skipped = false
    session.ready { skipped = $0 == .skip }
    precondition(cached.download.isHidden && !cached.restart.isHidden && !cached.skip.isHidden)
    precondition(button.popover.isShown && session.phase == .ready && !skipped)
    cached.skip.performClick(nil)
    precondition(skipped && button.isHidden && !button.popover.isShown)
    print("업데이트 알림과 편집 위치, 두 창의 진행률, 숨기기·취소와 재시작 확인 통과")
}
