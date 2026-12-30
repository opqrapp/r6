import Foundation

extension DesktopService {
    // The pasteboard holds a nonce only. Crossing an account or library boundary
    // invalidates the capture. A cross-space paste always requires review.
    func reviewPaste(_ request: DesktopRequest, document: UInt64, target: OpenWorkspace,
                     library: WorkspaceLibrary) async throws -> PanelResult {
        guard let clip = fileClipboard, clip.marker == UUID(uuidString: request.text),
              clip.store != target.store.id, !clip.items.isEmpty,
              let from = library.choices.first(where: { $0.copy?.localID == clip.store }),
              let destination = library.choices.first(where: { $0.copy?.localID == target.store.id }),
              !library.offline, !paused else { throw AccountError.transfer("changed") }
        _ = try requireStore(organize: true)
        let targetItems = try target.store.explorerEntries()
        let selected = try request.target == 0 ? nil : entry(request.target)
        let parent = selected?.kind == .folder ? selected?.id : selected?.parent
        let folder = targetItems.first { $0.id == parent }
        guard parent == nil || folder?.kind == .folder else { throw AccountError.transfer("changed") }
        let source = try await workspaceForTabs(from, library: library)
        try Task.checkCancellation()
        guard self.library === library, opened?.store === target.store, fileClipboard?.marker == clip.marker,
              source.store.id == clip.store else { throw AccountError.transfer("changed") }
        let entries = try source.store.explorerEntries()
        try clip.validate(entries, parent: nil)
        let roots = clip.items.map(\.entry)
        _ = try source.store.transferSelection(roots)
        return try await reviewTransfer(roots, move: clip.move, folder: folder, source: source, target: target,
                                        destination: destination, library: library, document: document)
    }

    func reviewTransfer(_ roots: [WorkspaceEntry], move: Bool, folder: WorkspaceEntry?,
                        source: OpenWorkspace, target: OpenWorkspace, destination: WorkspaceChoice,
                        library: WorkspaceLibrary, document: UInt64, fromDrop: Bool = false) async throws -> PanelResult {
        guard let root = roots.first else { throw WorkspaceStoreError.invalidEntry }
        guard self.library === library, let active = opened,
              let origin = library.choices.first(where: { $0.copy?.matches(source) == true }) else {
            throw AccountError.transfer("changed")
        }
        // The selected document and tab store belong to the reviewing window.
        // An inactive source is resolved by its own choice on every subsequent action.
        let key = issueID()
        transfer.choices[key] = .init(root: root, document: document, destination: destination, move: move,
                                      origin: active.store === source.store ? nil : origin,
                                      folder: folder, choseFolder: true,
                                      companions: Array(roots.dropFirst()), fromDrop: fromDrop)
        let proposal = DesktopRequest(panel: 10, command: move ? 191 : 190, target: key, text: "")
        return try await transferPanel(proposal, document: document, borrowed: (source, target))
    }
}
