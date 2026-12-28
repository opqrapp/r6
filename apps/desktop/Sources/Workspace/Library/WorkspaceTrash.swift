import AppKit

extension WorkspaceApplication {
    func trashWorkspace(_ remote: AccountWorkspace, library: WorkspaceLibrary) async throws {
        let fallback: OpenWorkspace?
        if windows.count == 1, windows.first?.remoteID == remote.id, openSpaces.count == 1 {
            fallback = try await defaultWorkspace(library)
            try requireCurrent(library)
        } else {
            fallback = nil
        }
        let targets = try await endingAccess(to: [remote], in: library, progress: "휴지통으로 이동 중…") {
            try await library.moveToTrash(remote)
        }
        if let fallback, let target = targets.first {
            do {
                try replace(target, with: fallback, entry: nil, library: library)
                return
            } catch {
                // Never leave a trashed workspace editable, even if the default document is unreadable.
                target.close()
                try present(fallback, library: library)
                return
            }
        }
        for target in targets { target.close() }
        if windows.isEmpty {
            let opened = try await defaultWorkspace(library)
            try present(opened, library: library)
        }
    }
}
