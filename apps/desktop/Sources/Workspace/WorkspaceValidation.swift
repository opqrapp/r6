import AppKit

extension WorkspaceWindow: NSMenuItemValidation {
    var canAddToSelection: Bool {
        if isPanelVisible(.organizations) {
            guard isPanelVisible(.pins),
                  (window?.firstResponder as? NSView)?.isDescendant(of: panel.organizations) != true else { return false }
        }
        return canOrganize && sidebar.activeSpaceVisible
            && sidebar.selectedOrganizationID == nil && sidebar.selectedSpace == nil
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if current?.isPrivateTab == true {
            switch item.action {
            case #selector(shareWorkspace(_:)), #selector(addComment(_:)), #selector(toggleComments(_:)),
                 #selector(toggleBranchPin(_:)), #selector(duplicateDocument(_:)), #selector(moveBranch(_:)),
                 #selector(copyBranch(_:)), #selector(revealCurrentDocument(_:)):
                return false
            default: break
            }
        }
        switch item.action {
        case #selector(moveTabBetweenWindows(_:)):
            if movesWindowOnTabDrag, let primary = panes.primary {
                item.title = "탭을 주 창으로 이동"
                return canTransferTab(to: primary)
            }
            item.title = "탭을 새 창으로 이동"
            return canMoveTab && paneLayout.activeTab != nil
        case #selector(addComment(_:)):
            return window?.firstResponder === editor && commentUI.anchor != nil
        case #selector(toggleComments(_:)):
            if commentUI.isDocumentOpen && commentUI.isPopupOpen { item.title = "토의에서 이어 보기" }
            else { item.title = commentUI.isDocumentOpen ? "문서 토의 가리기" : "문서 토의 보기" }
            return currentID != nil
        case #selector(toggleCompletedRows(_:)):
            guard let editor, !importing, window?.attachedSheet == nil, !panes.switching else { return false }
            item.title = editor.hidesCompletedRows ? "완료된 항목 보기" : "완료된 항목 숨기기"
            return true
        case #selector(toggleInbox(_:)):
            item.title = isPanelVisible(.comments) ? "인박스 가리기" : "인박스 보기"
        case #selector(newWorkspaceDocument(_:)), #selector(newWorkspaceFolder(_:)),
             #selector(addFile(_:)), #selector(importOutline(_:)):
            return canAddToSelection
        case #selector(duplicateDocument(_:)), #selector(moveBranch(_:)), #selector(copyBranch(_:)):
            return canOrganize && currentID != nil
        case #selector(attachFile(_:)):
            return canEdit && currentID != nil
        case #selector(shareWorkspace(_:)):
            return collaboration.access != nil
        case #selector(toggleNavigation(_:)):
            item.title = anySidebarVisible ? "사이드바 가리기" : "사이드바 보기"
        case #selector(toggleBranchPin(_:)):
            guard let row = editor?.workspaceRowID else { return false }
            item.title = navigation.pins.contains(.branch(row)) ? "이 가지를 즐겨찾기에서 제거" : "이 가지를 즐겨찾기에 추가"
        case #selector(revealCurrentDocument(_:)):
            return currentID != nil
        case #selector(findInCurrentDocument(_:)):
            return panel.find.canSearchCurrentDocument && !panel.search.input.hasMarkedText()
        case #selector(configureSync(_:)):
            return syncUI.binding != nil
        case #selector(toggleSync(_:)):
            item.title = syncUI.paused ? "동기화 재개" : "동기화 일시 정지"
            return syncUI.binding != nil
        case #selector(retrySync(_:)):
            return syncUI.binding != nil && !syncUI.paused
        default: break
        }
        return true
    }
}
