import AppKit

/// The pasteboard contains an opaque marker. An inactive workspace only contributes a list of entries.
@MainActor
final class WorkspaceFileClipboard: NSObject, NSPasteboardTypeOwner {
    private static let type = NSPasteboard.PasteboardType("app.r6.workspace-file")
    private weak var sidebar: WorkspaceSidebar?
    private weak var pane: PaneWorkspace?
    private weak var source: SidebarSpace?
    private let board: NSPasteboard
    private var change = 0
    let transfer: WorkspaceFileTransfer?
    let entries: [WorkspaceEntry]
    let move: Bool
    var reviewing = false

    init(_ request: SidebarFileRequest, local: WorkspaceFileTransfer?, owner: WorkspaceWindow, board: NSPasteboard) {
        assert(!request.entries.isEmpty)
        self.transfer = local
        self.entries = local.map { [$0.source] } ?? request.entries
        self.move = request.command == .cut
        self.source = request.space
        self.sidebar = owner.sidebar
        self.board = board
        if local != nil { pane = owner.space }
        super.init()
        change = board.declareTypes([Self.type], owner: self)
        owner.sidebar.pendingClipboard = self
        if let pane { pane.fileClipboard = self }
        else { owner.sidebar.displayFileClipboard(nil) }
    }

    var isCurrent: Bool {
        guard board.changeCount == change else { return false }
        // Opening a destination preview can release the source's last tab.
        if let pane { return pane.fileClipboard === self }
        return sidebar?.pendingClipboard === self
    }

    func origin(in tree: WorkspaceSidebar) -> SidebarSpace? {
        guard isCurrent else { return nil }
        if let sidebar, sidebar === tree { return source }
        // Other windows may share an open package but never another window's preview.
        guard let pane, pane.selectedWindows.contains(where: { $0.sidebar === tree }) else { return nil }
        return tree.active
    }

    func clear() {
        if sidebar?.pendingClipboard === self {
            sidebar?.pendingClipboard = nil
            sidebar?.displayFileClipboard(nil)
        }
        if pane?.fileClipboard === self { pane?.fileClipboard = nil }
    }

    nonisolated func pasteboard(_ sender: NSPasteboard, provideDataForType type: NSPasteboard.PasteboardType) {
        sender.setData(Data(), forType: type)
    }

    nonisolated func pasteboardChangedOwner(_ sender: NSPasteboard) {
        Task { @MainActor [weak self] in self?.clear() }
    }
}

extension PaneWorkspace {
    func cancelFileTransfer(_ message: String) {
        let reviewing = fileClipboard?.reviewing == true
        fileClipboard?.clear()
        if !reviewing {
            for owner in selectedWindows { owner.sidebar.fileStatus.notice(message) }
        }
    }
}
