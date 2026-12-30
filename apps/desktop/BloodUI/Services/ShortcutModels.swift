import AppKit

struct ShortcutDefinition: Decodable {
    let title: String
    let op, a: UInt64

    // Stable identifiers preserve the original editor's @command searches and rules.
    var id: String {
        switch (op, a) {
        case (631, _): "file.chooseFile"
        case (140, _): "save:"
        case (141, _): "saveAs:"
        case (590, _): "view.toggleCompletedRows"
        case (591, 0): "selection.selectWord"
        case (591, 1): "selection.selectSentence"
        case (591, 2): "selection.selectParagraph"
        case (591, 3): "selection.expandSelection"
        case (591, 4): "selection.contractSelection"
        case (592, _): "outline.toggleOutlineMode"
        case (593, _): "outline.focusOut"
        case (594, _): "view.toggleNavigation"
        case (595, _): "view.revealCurrentDocument"
        case (596...598, 0...3):
            ["pane.focus.", "pane.shift.", "pane.resize."][Int(op - 596)] + ["right", "down", "left", "up"][Int(a)]
        case (600, _): "outline.toggleBranchPin"
        case (183, _): "outline.moveBranch"
        case (184, _): "outline.copyBranch"
        case (599, _): "outline.newRow"
        case (603, _): "pane.showMoveMenu"
        case (145, 2): "file.configureSync"
        case (145, 3): "file.downloadWorkspace"
        case (120, _): "pane.showList"
        case (274, 0): "pane.moveTabLeft"
        case (274, 1): "pane.moveTabRight"
        case (109, 7): "view.toggleComments"
        case (109, 8): "file.shareWorkspace"
        case (115, _): "file.newDocumentHere"
        case (116, _): "file.newWorkspaceFolder"
        case (142, _): "file.importOutline"
        case (144, _): "file.addFile"
        case (145, 0): "file.toggleSync"
        case (145, 1): "file.retrySync"
        case (186, _): "file.attachFile"
        case (233, _): "file.chooseDocumentLink"
        case (130, _): "app.keyboardShortcuts"
        case (113, _): "view.commandPalette"
        case (109, 6): "app.settings"
        case (109, 5): "view.toggleInbox"
        case (48, 0): "outline.focusInRow"
        case (48, 1): "outline.focusParent"
        case (48, 2): "outline.goHome"
        case (112, _): "search.open"
        case (147, _): "search.currentDocument"
        case (150, _): "comment.add"
        case (148, _): "edit.editWebLink"
        case (622, _): "edit.pasteImage"
        case (621, _): "edit.editSelectedImage"
        case (103, 0): "pane.splitRight"
        case (103, 1): "pane.splitDown"
        case (103, 2): "pane.splitLeft"
        case (103, 3): "pane.splitUp"
        case (104, _): "pane.zoom"
        case (106, _): "pane.newTab"
        case (270, _): "pane.moveTabBetweenWindows"
        case (272, _): "pane.reopenTab"
        case (273, _): "pane.balance"
        case (101, _): "pane.closeTab"
        case (107, 0): "pane.nextTab"
        case (108, 0): "pane.previousTab"
        case (107, 1): "pane.forward"
        case (108, 1): "pane.back"
        case (49, 1): "selection.selectBranch"
        case (40, 3): "outline.newChild"
        case (40, 9): "outline.duplicateRows"
        case (40, 10): "outline.deleteRows"
        case (40, 12): "outline.indentRow"
        case (40, 13): "outline.outdentRow"
        case (40, 14): "outline.moveRowUp"
        case (40, 15): "outline.moveRowDown"
        case (40, 19): "outline.groupRows"
        case (43, 0): "outline.collapseRow"
        case (43, 1): "outline.expandRow"
        case (43, 2): "outline.collapseCompletely"
        case (43, 3): "outline.expandCompletely"
        default: "r6.command.\(op).\(a)"
        }
    }

    var category: String {
        if op == 130 || (op == 109 && a == 6) { return "스페이서" }
        if op == 109 && a == 8 { return "파일" }
        if op == 49 && a == 1 { return "선택" }
        return switch op {
        case 148, 150, 621, 622: "편집"
        case 41, 45, 52, 53, 153: "서식"
        case 44, 112, 147: "보기"
        case 591: "선택"
        case 40...59, 183, 184, 592, 593, 599, 600: "개요"
        case 101...108, 120, 270...278, 596, 603: "탭과 패널"
        case 597, 598: "패널 위치 및 크기"
        case 109, 113, 118, 129, 130, 590, 594, 595: "보기"
        default: "파일"
        }
    }

    var syncOnly: Bool {
        op == 145 || (233...235).contains(op) || (op == 109 && a == 8)
    }

    var isExtension: Bool { id.hasPrefix("r6.command.") || id == "file.downloadWorkspace" }

    // AppKit responder-chain actions have no Blood opcode. Keep them in both the
    // shortcut table and conflict resolution, separate from pane.closeTab.
    static var systemCommands: [DesktopCommand] {
        let shortcuts: [(String, String, String, CommandShortcut)] = [
            ("hide:", "스페이서 가리기", "스페이서", CommandShortcut("h")),
            ("hideOtherApplications:", "다른 항목 가리기", "스페이서", CommandShortcut("h", [.command, .option])),
            ("terminate:", "스페이서 종료", "스페이서", CommandShortcut("q")),
            ("closePaneOrWindow:", "닫기", "파일", CommandShortcut("w")),
            ("performClose:", "윈도우 닫기", "파일", CommandShortcut("W")),
            ("undo:", "실행 취소", "편집", CommandShortcut("z")),
            ("redo:", "실행 복귀", "편집", CommandShortcut("Z")),
            ("cut:", "오려두기", "편집", CommandShortcut("x")),
            ("copy:", "복사하기", "편집", CommandShortcut("c")),
            ("paste:", "붙여넣기", "편집", CommandShortcut("v")),
            ("selectAll:", "모두 선택", "편집", CommandShortcut("a")),
            ("performMiniaturize:", "최소화", "윈도우", CommandShortcut("m"))
        ]
        return shortcuts.map { DesktopCommand(id: $0.0, title: $0.1, shortcut: $0.3, category: $0.2) }
    }

    var fixed: CommandShortcut? {
        switch op {
        case 140: CommandShortcut("s")
        case 141: CommandShortcut("s", [.command, .shift])
        default: nil
        }
    }
}

struct ShortcutStroke: Decodable {
    let key: String
    let mods: UInt64
    let second: String
    let second_mods: UInt64

    func value() throws -> CommandShortcut {
        func stroke(_ value: String, _ bits: UInt64) throws -> CommandStroke {
            guard bits < 16, value.unicodeScalars.count == 1, value.lowercased().unicodeScalars.count == 1 else {
                throw BindingIssue("영문, 숫자 또는 기능 키를 누르세요.")
            }
            var modifiers: NSEvent.ModifierFlags = []
            if bits & 1 != 0 { modifiers.insert(.command) }
            if bits & 2 != 0 { modifiers.insert(.shift) }
            if bits & 4 != 0 { modifiers.insert(.option) }
            if bits & 8 != 0 { modifiers.insert(.control) }
            return CommandStroke(value, modifiers)
        }
        return try CommandShortcut(first: stroke(key, mods), second: second.isEmpty ? nil : stroke(second, second_mods))
    }
}

struct ShortcutEvent: Decodable {
    let stroke: ShortcutStroke
    let field, sidebar, tabs, panes, group, document: UInt64
    let writable, selection, multiple, code, file: Bool
    let language: String

    func context(isPrivate: Bool) -> [String: String] {
        let names = ["", "pins", "favorites", "search", "organizations", "inbox", "settings", "comments",
                     "sharing", "publication", "workspaces", "palette", "more", "tabs", "settings", "settings"]
        let visible = sidebar < names.count ? names[Int(sidebar)] : ""
        let editor = document != 0 && field == 0
        let search = field == 112
        let side = search || (field != 0 && sidebar != 0)
        let values = [
            "editorTextFocus": String(editor), "editorFocus": String(editor),
            "textInputFocus": String(editor || field != 0), "inputFocus": String(editor || field != 0),
            "editorHasSelection": String(selection), "editorHasMultipleSelections": String(multiple),
            "editorReadonly": String(!writable), "sideBarFocus": String(side),
            "sideBarVisible": String(sidebar != 0), "searchViewletVisible": String(sidebar == 3),
            "searchInputFocus": String(search), "panelFocus": String(side),
            "activePanel": side ? visible : "", "activeViewlet": visible,
            "activeEditor": document == 0 ? "" : "outline", "editorLangId": language,
            "resourceExtname": document == 0 ? "" : ".r6", "workspaceFolderCount": file ? "0" : "1",
            "multipleEditorGroups": String(panes > 1), "activeEditorGroupIndex": String(group),
            "isMac": "true", "isWeb": "false", "hasDocument": String(document != 0),
            "canEdit": String(writable), "inCodeBlock": String(code), "hasMultipleTabs": String(tabs > 1),
            "isPrivateTab": String(isPrivate)
        ]
        assert(Set(values.keys) == CommandWhen.keys)
        return values
    }
}
