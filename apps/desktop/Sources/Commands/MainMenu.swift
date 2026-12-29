import AppKit

private extension NSMenu {
    @MainActor
    func command(_ id: String, _ title: String, _ action: Selector, _ key: String = "",
                 _ modifiers: NSEvent.ModifierFlags = .command, target: AnyObject? = nil) {
        let command = DesktopCommand(id: id, title: title, shortcut: key.isEmpty ? nil : CommandShortcut(key, modifiers))
        let item = command.menuItem(action: action)
        item.target = target
        addItem(item)
    }

    func command(_ title: String, _ action: Selector, _ key: String = "",
                 _ modifiers: NSEvent.ModifierFlags = .command) {
        addItem(withTitle: title, action: action, keyEquivalent: key).keyEquivalentModifierMask = modifiers
    }
}

@MainActor
func makeMainMenu(for workspaceApp: WorkspaceApplication, sync: Bool,
                  editorModules: [EditorCommandModule] = EditorCommandModule.builtIns) -> (main: NSMenu, windows: NSMenu) {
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
    application.addItem(DesktopCommand.settings.menuItem(action: #selector(WorkspaceWindow.showSettings(_:))))
    application.addCommands(WorkspaceMenuCommand.application)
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
    file.command("file.chooseFile", "열기…", #selector(WorkspaceApplication.chooseFile(_:)), "o", target: workspaceApp)
    file.addItem(.separator())
    if sync {
        file.command("file.chooseDocumentLink", "문서 링크 열기…", #selector(WorkspaceApplication.chooseDocumentLink(_:)), "O", target: workspaceApp)
        file.command("file.shareWorkspace", "공유하기…", #selector(WorkspaceWindow.shareWorkspace(_:)))
        file.command("file.configureSync", "동기화 설정…", #selector(WorkspaceWindow.configureSync(_:)))
        file.command("file.retrySync", "지금 동기화", #selector(WorkspaceWindow.retrySync(_:)))
        file.command("file.toggleSync", "동기화 일시 정지", #selector(WorkspaceWindow.toggleSync(_:)))
        file.addItem(.separator())
    }
    file.command("file.newDocumentHere", "새 문서", #selector(WorkspaceApplication.newDocumentHere(_:)), "n", target: workspaceApp)
    file.command("file.newWorkspaceFolder", "새 폴더…", #selector(WorkspaceWindow.newWorkspaceFolder(_:)), "n", [.option, .command])
    file.command("file.addFile", "파일 추가…", #selector(WorkspaceWindow.addFile(_:)))
    file.command("file.importOutline", "문서 가져오기…", #selector(WorkspaceWindow.importOutline(_:)))
    file.command("file.attachFile", "파일 첨부…", #selector(WorkspaceWindow.attachFile(_:)))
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
    edit.command("edit.pasteImage", "이미지로 붙여넣기", #selector(OutlineEditor.pasteImage(_:)))
    edit.command("edit.editSelectedImage", "이미지 표시 설정…", #selector(OutlineEditor.editSelectedImage(_:)))
    edit.command("모두 선택", #selector(NSText.selectAll(_:)), "a")
    edit.addItem(.separator())
    edit.addItem(WebLinkCommands.edit.menuItem(action: #selector(OutlineEditor.editWebLink(_:))))
    edit.addCommands(WorkspaceMenuCommand.edit)

    let selection = menu("선택")
    let outline = menu("개요")
    outline.command("outline.toggleBranchPin", "이 가지를 즐겨찾기에 추가", #selector(WorkspaceWindow.toggleBranchPin(_:)))
    outline.command("outline.moveBranch", "다른 문서로 가지 이동…", #selector(WorkspaceWindow.moveBranch(_:)))
    outline.command("outline.copyBranch", "다른 문서로 가지 복사…", #selector(WorkspaceWindow.copyBranch(_:)))

    let view = menu("보기")
    view.addCommands(WorkspaceMenuCommand.view)
    #if !R6_RELEASE
    if !sync {
        view.addItem(withTitle: "검색 예시 열기", action: #selector(WorkspaceApplication.openFindExample(_:)),
                     keyEquivalent: "").target = workspaceApp
    }
    #endif
    view.command("view.toggleNavigation", "사이드바 가리기", #selector(WorkspaceWindow.toggleNavigation(_:)), "s", [.control, .command])
    view.command("view.revealCurrentDocument", "탐색기에서 보기", #selector(WorkspaceWindow.revealCurrentDocument(_:)))
    view.command("view.toggleComments", "문서 토의 보기", #selector(WorkspaceWindow.toggleComments(_:)))
    view.addItem(DesktopCommand.inbox.menuItem(action: #selector(WorkspaceWindow.toggleInbox(_:))))

    menu("탭과 패널").installPaneCommands()

    let windows = menu("윈도우")
    windows.command("최소화", #selector(NSWindow.performMiniaturize(_:)), "m")
    windows.command("확대/축소", #selector(NSWindow.performZoom(_:)))
    windows.addItem(.separator())
    windows.command("모두 앞으로 가져오기", #selector(NSApplication.arrangeInFront(_:)))
    EditorCommandModule.install(editorModules, in: menus, selection: selection, outline: outline)
    return (menus, windows)
}
