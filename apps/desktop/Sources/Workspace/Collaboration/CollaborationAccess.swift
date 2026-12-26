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
    var inherited: Bool?

    var isDirectShare: Bool { role != .owner && inherited != true }
    var canEdit: Bool { role != .viewer }
    var canOrganize: Bool { canEdit && documentID == nil }
}

extension AccountWorkspace {
    var access: CollaborationAccess? {
        role.map { CollaborationAccess(role: $0, documentID: documentID, inherited: inherited) }
    }
}

extension WorkspaceLibrary {
    func access(for binding: SyncBinding, at url: URL) -> CollaborationAccess? {
        let copy = copies.first { $0.remoteID == binding.workspace && $0.path == url.path }
        if let access = copy?.access { return access }
        if let remote = available.first(where: { $0.id == binding.workspace }) { return remote.access }
        // Only legacy administrator copies can lack explicit access.
        if profile.managedOrganization(binding.account?.organizationID) == nil {
            return CollaborationAccess(role: .viewer, documentID: binding.account?.documentID)
        }
        return nil
    }
}
