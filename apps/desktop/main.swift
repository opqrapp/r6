import AppKit

final class R6Application: NSApplication {
    override func terminate(_ sender: Any?) {
        guard workspaceApp.prepareToQuit() else { return }
        // AppKit checks for unsaved edits before calling applicationShouldTerminate.
        let pending = DispatchGroup()
        for case let document as OutlineDocument in NSDocumentController.shared.documents {
            pending.enter()
            document.afterCommittingInput { pending.leave() }
        }
        pending.notify(queue: .main) { super.terminate(sender) }
    }
}

extension NSMenu {
    func command(_ title: String, _ action: Selector, _ key: String = "",
                 _ modifiers: NSEvent.ModifierFlags = .command) {
        addItem(withTitle: title, action: action, keyEquivalent: key).keyEquivalentModifierMask = modifiers
    }
}

// Reject a mismatched or unfinished build before AppKit opens the user's defaults.
let identifier = Bundle.main.bundleIdentifier
let releaseChannel = identifier == AppChannel.beta.bundleIdentifier || identifier == AppChannel.prod.bundleIdentifier
#if R6_RELEASE
guard identifier == AppChannel.prod.bundleIdentifier,
      Bundle.main.object(forInfoDictionaryKey: "R6StagedBuild") == nil else {
    FileHandle.standardError.write(Data("배포 준비 중인 앱입니다. GitHub Releases에서 설치하세요.\n".utf8))
    exit(EXIT_FAILURE)
}
#else
guard !releaseChannel else {
    FileHandle.standardError.write(Data("개발 빌드로 베타 또는 정식 앱을 실행할 수 없습니다.\n".utf8))
    exit(EXIT_FAILURE)
}
#endif

let app = R6Application.shared
do {
    guard identifier != nil else {
        throw WorkspaceIssue("빌드한 앱 번들을 실행하세요. ./script/build_and_run.sh")
    }
    _ = try WorktreeProfile.startup.get()
} catch {
    FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
    NSAlert(error: error).runModal()
    exit(EXIT_FAILURE)
}
AppSettings.applyAppearance()
let session = AuthSession()
let documents = AuthDocumentController(session: session)
let workspaceApp = WorkspaceApplication(session: session, documents: documents)
app.delegate = workspaceApp
app.setActivationPolicy(.regular)
precondition(NSDocumentController.shared === documents)
documents.autosavingDelay = 2
let menus = NSMenu.r6Menu()

@MainActor
func menu(_ title: String) -> NSMenu {
    let menu = NSMenu.r6Menu(title: title)
    menus.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = menu
    return menu
}

let appName = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? AppChannel.productName
let application = menu(appName)
application.command("\(appName)에 관하여", #selector(NSApplication.orderFrontStandardAboutPanel(_:)))
application.command("설정…", #selector(WorkspaceWindow.showSettings(_:)), ",")
application.addItem(withTitle: "로그아웃…", action: #selector(WorkspaceApplication.logout(_:)),
                    keyEquivalent: "").target = workspaceApp
#if R6_RELEASE
if AppChannel.current != .dev {
    AppUpdates.shared.addMenuItems(to: application)
}
#endif
application.addItem(.separator())
application.command("\(appName) 가리기", #selector(NSApplication.hide(_:)), "h")
application.command("다른 항목 가리기", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option])
application.command("모두 보기", #selector(NSApplication.unhideAllApplications(_:)))
application.addItem(.separator())
application.command("\(appName) 종료", #selector(NSApplication.terminate(_:)), "q")

let file = menu("파일")
file.addItem(withTitle: "열기…", action: #selector(WorkspaceApplication.chooseFile(_:)), keyEquivalent: "o").target = workspaceApp
file.addItem(.separator())
if WorktreeProfile.current?.isSync != false {
    file.addItem(withTitle: "문서 링크 열기…", action: #selector(WorkspaceApplication.chooseDocumentLink(_:)),
                 keyEquivalent: "O").target = workspaceApp
    file.command("공유하기…", #selector(WorkspaceWindow.shareWorkspace(_:)))
    file.command("동기화 설정…", #selector(WorkspaceWindow.configureSync(_:)))
    file.command("지금 동기화", #selector(WorkspaceWindow.retrySync(_:)))
    file.command("동기화 일시 정지", #selector(WorkspaceWindow.toggleSync(_:)))
    file.addItem(.separator())
}
file.addItem(withTitle: "새 문서", action: #selector(WorkspaceApplication.newDocumentHere(_:)), keyEquivalent: "n").target = workspaceApp
file.command("새 폴더…", #selector(WorkspaceWindow.newWorkspaceFolder(_:)), "n", [.option, .command])
file.command("파일 추가…", #selector(WorkspaceWindow.addFile(_:)))
file.command("문서 가져오기…", #selector(WorkspaceWindow.importOutline(_:)))
file.command("파일 첨부…", #selector(WorkspaceWindow.attachFile(_:)))
file.addItem(.separator())
file.command("새 개요 파일", #selector(NSDocumentController.newDocument(_:)))
file.addItem(.separator())
file.command("닫기", #selector(NSWindow.closePaneOrWindow(_:)), "w")
file.command("윈도우 닫기", #selector(NSWindow.performClose(_:)), "w", [.shift, .command])
file.command("저장…", #selector(NSDocument.save(_:)), "s")
file.command("다른 이름으로 저장…", #selector(NSDocument.saveAs(_:)), "s", [.command, .shift])

let edit = menu("편집")
edit.command("실행 취소", #selector(OutlineEditor.undo(_:)), "z")
edit.command("실행 복귀", #selector(OutlineEditor.redo(_:)), "z", [.command, .shift])
edit.addItem(.separator())
edit.command("오려두기", #selector(NSText.cut(_:)), "x")
edit.command("복사하기", #selector(NSText.copy(_:)), "c")
edit.command("붙여넣기", #selector(NSText.paste(_:)), "v")
edit.command("이미지로 붙여넣기", #selector(OutlineEditor.pasteImage(_:)))
edit.command("이미지 표시 설정…", #selector(OutlineEditor.editSelectedImage(_:)))
edit.command("모두 선택", #selector(NSText.selectAll(_:)), "a")
edit.addItem(.separator())
edit.command("댓글 추가", #selector(WorkspaceWindow.addComment(_:)), "m", [.command, .shift])

let selection = menu("선택")
selection.command("단어 선택", #selector(NSTextView.selectWord(_:)), "w", .control)
selection.command("문장 선택", #selector(OutlineEditor.selectSentence(_:)), "s", .control)
selection.command("문단 선택", #selector(NSTextView.selectParagraph(_:)), "l", [.shift, .command])
selection.command("가지 선택", #selector(OutlineEditor.selectBranch(_:)), "b", [.shift, .command])
selection.addItem(.separator())
selection.command("선택 확장", #selector(OutlineEditor.expandSelection(_:)),
                  String(Unicode.Scalar(NSUpArrowFunctionKey)!), [.option, .command])
selection.command("선택 축소", #selector(OutlineEditor.contractSelection(_:)),
                  String(Unicode.Scalar(NSDownArrowFunctionKey)!), [.option, .command])

let outline = menu("개요")
outline.command("텍스트 · 개요 모드 전환", #selector(OutlineEditor.toggleOutlineMode(_:)))
outline.addItem(.separator())
outline.command("새 행", #selector(OutlineEditor.newRow(_:)), "\r")
outline.command("새 자식 행", #selector(OutlineEditor.newChild(_:)), "\r", [.shift, .command])
outline.command("행 묶기", #selector(OutlineEditor.groupRows(_:)), "g", [.option, .command])
outline.command("행 복제", #selector(OutlineEditor.duplicateRows(_:)), "d", [.shift, .command])
outline.command("행 삭제", #selector(OutlineEditor.deleteRows(_:)), "k", [.shift, .command])
outline.addItem(.separator())
outline.command("들여쓰기", #selector(OutlineEditor.indentRow(_:)),
                String(Unicode.Scalar(NSRightArrowFunctionKey)!), [.control, .command])
outline.command("내어쓰기", #selector(OutlineEditor.outdentRow(_:)),
                String(Unicode.Scalar(NSLeftArrowFunctionKey)!), [.control, .command])
outline.addItem(.separator())
outline.command("위로 이동", #selector(OutlineEditor.moveRowUp(_:)),
                String(Unicode.Scalar(NSUpArrowFunctionKey)!), [.control, .command])
outline.command("아래로 이동", #selector(OutlineEditor.moveRowDown(_:)),
                String(Unicode.Scalar(NSDownArrowFunctionKey)!), [.control, .command])
outline.addItem(.separator())
outline.command("접기", #selector(OutlineEditor.collapseRow(_:)), "9")
outline.command("펼치기", #selector(OutlineEditor.expandRow(_:)), "0")
outline.command("하위 행까지 접기", #selector(OutlineEditor.collapseCompletely(_:)), "9", [.option, .command])
outline.command("하위 행까지 펼치기", #selector(OutlineEditor.expandCompletely(_:)), "0", [.option, .command])
outline.addItem(.separator())
outline.command("이 가지에 집중", #selector(OutlineEditor.focusInRow(_:)),
                String(Unicode.Scalar(NSRightArrowFunctionKey)!), [.option, .command])
outline.command("한 단계 위로", #selector(OutlineEditor.focusOutRow(_:)),
                String(Unicode.Scalar(NSLeftArrowFunctionKey)!), [.option, .command])
outline.command("전체 개요 보기", #selector(OutlineEditor.goHome(_:)))

outline.addItem(.separator())
outline.command("이 가지를 즐겨찾기에 추가", #selector(WorkspaceWindow.toggleBranchPin(_:)))
outline.command("다른 문서로 가지 이동…", #selector(WorkspaceWindow.moveBranch(_:)))
outline.command("다른 문서로 가지 복사…", #selector(WorkspaceWindow.copyBranch(_:)))

let view = menu("보기")
view.command("찾기…", #selector(WorkspaceWindow.quickMove(_:)), "k")
view.command("현재 문서에서 찾기…", #selector(WorkspaceWindow.findInCurrentDocument(_:)), "f")
view.command("완료된 항목 숨기기", #selector(WorkspaceWindow.toggleCompletedRows(_:)))
#if !R6_RELEASE
if WorktreeProfile.current?.isSync == false {
    view.addItem(withTitle: "검색 예시 열기", action: #selector(WorkspaceApplication.openFindExample(_:)),
                 keyEquivalent: "").target = workspaceApp
}
#endif
view.command("사이드바 가리기", #selector(WorkspaceWindow.toggleNavigation(_:)), "s", [.control, .command])
view.command("탐색기에서 보기", #selector(WorkspaceWindow.revealCurrentDocument(_:)))
view.command("문서 댓글 보기", #selector(WorkspaceWindow.toggleComments(_:)))
view.command("인박스 보기", #selector(WorkspaceWindow.toggleInbox(_:)))

menu("탭과 패널").installPaneCommands()

let windows = menu("윈도우")
windows.command("최소화", #selector(NSWindow.performMiniaturize(_:)), "m")
windows.command("확대/축소", #selector(NSWindow.performZoom(_:)))
windows.addItem(.separator())
windows.command("모두 앞으로 가져오기", #selector(NSApplication.arrangeInFront(_:)))
app.mainMenu = menus
app.windowsMenu = windows
app.run()
