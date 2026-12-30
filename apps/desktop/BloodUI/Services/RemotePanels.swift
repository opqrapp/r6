import Foundation

extension DesktopService {
    func panelRows(_ request: DesktopRequest, document: UInt64, library: WorkspaceLibrary,
                   space: OpenWorkspace) async throws -> PanelResult {
        guard let api, api == library.api else { throw AccountError.authentication }
        switch request.panel {
        case 3: return try await openFindResult(request, library: library, space: space)
        case 4: return try await organizations(request, document: document, library: library)
        case 8, 9:
            let item = try entry(document)
            guard space.binding.account?.localOnly != true, item.kind == .document, !item.isPrivateEntry,
                  space.binding.account?.documentID == nil else {
                return PanelResult(rows: [DesktopRow("동기화된 일반 문서를 선택하세요.",
                                                       "로컬 전용 공간과 비공개 초안에서는 사용할 수 없습니다.")])
            }
            if request.panel == 9 { return try await publication(request, item: item, space: space, library: library) }
            return try await sharing(request, item: item, space: space, library: library)
        case 17: return try await PanelResult(rows: presencePanel(request, document: document))
        case 10:
            if request.command == 252 { return try await reviewPaste(request, document: document, target: space, library: library) }
            if request.command == 253 {
                return try await reviewSpaceDrop(request, document: document, active: space, library: library)
            }
            if request.command == 254 || request.command == 255 {
                return try await openPreviewItem(request, active: space, library: library)
            }
            if request.command == 239 {
                let url = URL(fileURLWithPath: request.text, isDirectory: true)
                try WorktreeProfile.checkWorkspace(url)
                if url.standardizedFileURL.path != space.store.url.standardizedFileURL.path {
                    let next = try await library.open(url, confirm: { _ in false })
                    try Task.checkCancellation()
                    guard opened?.store === space.store, self.api == library.api else { throw AccountError.authentication }
                    try activate(next, in: library)
                    return PanelResult(rows: [], switched: true)
                }
            }
            if request.command == 233 { return try await followLink(request.text, space: space, library: library) }
            if (188...191).contains(request.command) {
                return try await transferPanel(request, document: document)
            }
            if request.command == 162 {
                guard let choice = library.choices.first(where: {
                    sidebarSpaces.spaces[$0.id] == request.target || tabs.identifiers[$0.id] == request.target
                }),
                      choice.id != space.binding.workspace ||
                      (choice.copy != nil && choice.copy?.localID != space.store.id) else {
                    throw WorkspaceStoreError.invalidEntry
                }
                let next = try await workspaceForTabs(choice, library: library)
                try Task.checkCancellation()
                guard opened?.store === space.store, self.api == library.api else { throw AccountError.authentication }
                try activate(next, in: library)
                return PanelResult(rows: [], switched: true)
            }
            return try await administerWorkspace(request, document: document, library: library, space: space)
        default: throw WorkspaceStoreError.invalidEntry
        }
    }

}
