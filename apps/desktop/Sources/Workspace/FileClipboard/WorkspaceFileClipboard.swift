import AppKit

/// Only an opaque marker leaves the app. File identity is local to this open workspace.
@MainActor
final class WorkspaceFileClipboard: NSObject, NSPasteboardTypeOwner {
    private static let type = NSPasteboard.PasteboardType("app.r6.workspace-file")
    private weak var space: PaneWorkspace?
    private let board: NSPasteboard
    private var change = 0
    let transfer: WorkspaceFileTransfer

    init(_ transfer: WorkspaceFileTransfer, in space: PaneWorkspace, board: NSPasteboard) {
        self.transfer = transfer
        self.space = space
        self.board = board
        super.init()
        change = board.declareTypes([Self.type], owner: self)
    }

    var isCurrent: Bool { board.changeCount == change && space?.fileClipboard === self }

    nonisolated func pasteboard(_ sender: NSPasteboard, provideDataForType type: NSPasteboard.PasteboardType) {
        sender.setData(Data(), forType: type)
    }

    nonisolated func pasteboardChangedOwner(_ sender: NSPasteboard) {
        Task { @MainActor [weak self] in
            guard let self, let space, space.fileClipboard === self else { return }
            space.fileClipboard = nil
        }
    }
}

extension PaneWorkspace {
    func cancelFileTransfer(_ message: String) {
        fileClipboard = nil
        for owner in selectedWindows { owner.sidebar.fileStatus.notice(message) }
    }
}
