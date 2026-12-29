import AppKit

extension WorkspaceWindow {
    /// Read current focus, never the window in which a rule was configured.
    var shortcutContext: [String: String] {
        let responder = window?.firstResponder
        let view = responder as? NSView
        let text = responder as? NSTextView
        let field = text?.isFieldEditor == true ? text?.delegate as? NSView : nil
        let focused = field ?? view
        let visible = SidebarMode.allCases.filter { isPanelVisible($0) }
        let mode = visible.first { mode in
            guard let content = panel.content(mode), let focused else { return false }
            return focused === content || focused.isDescendant(of: content)
        }
        let search = responder === panel.search.input
        let sidebar = mode != nil || search
        let active = (search ? SidebarMode.search : mode)?.rawValue ?? ""
        let editor = self.editor
        let editorFocus = editor != nil && responder === editor
        let selection = editor?.selectedRanges ?? []
        let group = paneLayout.groups.firstIndex { $0.id == paneLayout.activePane }
        var language = editor == nil ? "" : "r6"
        var code = false
        if let editor, !editor.lines.isEmpty, editor.selectedRange().location != NSNotFound {
            let line = editor.lines[editor.line(at: editor.selectedRange().location)]
            if line.controls.style == .code, editor.outline.rows.indices.contains(line.row) {
                code = true
                language = editor.outline.rows[line.row].language ?? "plaintext"
            }
        }
        let values = [
            "editorTextFocus": String(editorFocus), "editorFocus": String(editorFocus),
            "textInputFocus": String(text != nil), "inputFocus": String(text != nil),
            "editorHasSelection": String(selection.contains { $0.rangeValue.length > 0 }),
            "editorHasMultipleSelections": String(selection.count > 1),
            "editorReadonly": String(!canEdit || editor?.isEditable != true),
            "sideBarFocus": String(sidebar), "sideBarVisible": String(!visible.isEmpty),
            "searchViewletVisible": String(visible.contains(.search)), "searchInputFocus": String(search),
            "panelFocus": String(sidebar), "activePanel": active,
            "activeViewlet": active.isEmpty ? (visible.first?.rawValue ?? "") : active,
            "activeEditor": editor == nil ? "" : "outline", "editorLangId": language,
            "resourceExtname": current == nil ? "" : ".r6", "workspaceFolderCount": String(hostedSpaces.count),
            "multipleEditorGroups": String(paneLayout.groups.count > 1),
            "activeEditorGroupIndex": String(group.map { $0 + 1 } ?? 0),
            "isMac": "true", "isWeb": "false", "hasDocument": String(current != nil),
            "canEdit": String(canEdit && editor?.isEditable == true), "inCodeBlock": String(code),
            "hasMultipleTabs": String((paneLayout.activeGroup?.tabs.count ?? 0) > 1),
            "isPrivateTab": String(current?.isPrivateTab == true)
        ]
        assert(Set(values.keys) == CommandWhen.keys)
        return values
    }
}
