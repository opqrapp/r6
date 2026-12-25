import Foundation

/// Expanding a tree never registers a workspace or leases an editor's package.
@MainActor
final class WorkspacePreviews {
    private struct Request {
        let choice: WorkspaceChoice
        let library: WorkspaceLibrary
        weak var sidebar: WorkspaceSidebar?
        weak var opened: WorkspaceStore?
    }

    private var waiting: [Request] = []
    private var running: [String: Task<Void, Never>] = [:]

    func expand(_ choice: WorkspaceChoice, library: WorkspaceLibrary, sidebar: WorkspaceSidebar,
                opened: WorkspaceStore?) {
        guard running[choice.id] == nil, !waiting.contains(where: { $0.choice.id == choice.id }) else { return }
        guard waiting.count < 32 else {
            sidebar.setPreview([], for: choice.id, error: "목록을 불러온 뒤 다시 펼쳐 주세요.")
            return
        }
        waiting.append(Request(choice: choice, library: library, sidebar: sidebar, opened: opened))
        loadNext()
    }

    func collapse(_ choice: WorkspaceChoice) {
        waiting.removeAll { $0.choice.id == choice.id }
        running.removeValue(forKey: choice.id)?.cancel()
        loadNext()
    }

    func cancelAll() {
        waiting.removeAll()
        for task in running.values { task.cancel() }
        running.removeAll()
    }

    private func loadNext() {
        // Leave server slots available for foreground opens and edits.
        while running.count < 2, !waiting.isEmpty {
            let request = waiting.removeFirst()
            let choice = request.choice
            guard request.sidebar?.isExpanded(choice) == true else { continue }
            running[choice.id] = Task { [weak self] in
                do {
                    try Task.checkCancellation()
                    let entries = try await request.library.previewEntries(choice, opened: request.opened)
                    try Task.checkCancellation()
                    request.sidebar?.setPreview(entries, for: choice.id)
                } catch {
                    guard !Task.isCancelled else { return }
                    request.sidebar?.setPreview([], for: choice.id, error: error.localizedDescription)
                }
                self?.running[choice.id] = nil
                self?.loadNext()
            }
        }
    }
}
