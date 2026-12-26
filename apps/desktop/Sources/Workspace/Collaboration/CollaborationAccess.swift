import Foundation

enum CollaborationRole: String, Codable, Sendable {
    case owner, editor, viewer

    var title: String {
        switch self {
        case .owner: "소유자"
        case .editor: "편집 가능"
        case .viewer: "보기 전용"
        }
    }
}

/// Document guests receive a separate server stream and can only change its outline.
struct CollaborationAccess: Codable, Equatable, Sendable {
    let role: CollaborationRole
    let documentID: String?

    var canEdit: Bool { role != .viewer }
    var canOrganize: Bool { canEdit && documentID == nil }
}

extension AccountWorkspace {
    var access: CollaborationAccess? {
        role.map { CollaborationAccess(role: $0, documentID: documentID) }
    }
}

extension WorkspaceLibrary {
    func access(for binding: SyncBinding, at url: URL) -> CollaborationAccess? {
        let copy = copies.first { $0.remoteID == binding.workspace && $0.path == url.path }
        if let access = copy?.access { return access }
        if let remote = available.first(where: { $0.id == binding.workspace }) { return remote.access }
        // Never infer edit access from a guest organization alone.
        if profile.organizations.contains(where: { $0.id == binding.account?.organizationID && $0.role == "guest" }) {
            return CollaborationAccess(role: .viewer, documentID: binding.account?.documentID)
        }
        return nil
    }
}
