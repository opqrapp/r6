import Foundation

enum CommentAgentAction: String, Sendable {
    case retry, apply, reject
}

protocol CommentAgentRequest {
    var id: String { get }
    var messageID: String { get }
    var agentID: String { get }
    var name: String { get }
}

extension CommentAgentRequest {
    var isValid: Bool {
        [id, messageID, agentID].allSatisfy { UUID(uuidString: $0)?.uuidString == $0 }
            && (1...180).contains(name.utf8.count) && name.rangeOfCharacter(from: .controlCharacters) == nil
    }

    func matches(_ message: CommentMessage, in thread: CommentThread, members: [CommentMember]) -> Bool {
        guard !thread.resolved, !thread.deleted, !message.edited, !message.deleted, message.delivery == .sent,
              messageID == message.id, let revision = message.agentRevisions?[agentID] else { return false }
        // The committed reply can arrive before the next status poll.
        guard !thread.hasAgentReply(id: id, authorID: agentID) else { return false }
        // A directory refresh can invalidate a cached action after polling has stopped.
        return members.isEmpty || members.contains { $0.userID == agentID && $0.agentRevision == revision }
    }
}

struct CommentAgentRun: CommentAgentRequest, Decodable, Equatable, Sendable {
    enum Status: String, Decodable {
        case queued, running, failed
    }

    let id: String
    let messageID: String
    let agentID: String
    let name: String
    let status: Status

    var title: String {
        switch status {
        case .queued: "\(name) · 답변 대기 중"
        case .running: "\(name) · 답변 작성 중"
        case .failed: "\(name) · 답변 실패"
        }
    }
}

struct CommentAgentProposal: CommentAgentRequest, Decodable, Equatable, Sendable {
    let id: String
    let messageID: String
    let agentID: String
    let name: String
    let preview: String
    let destructive: Bool
    let base: String

    var hasValidPreview: Bool {
        UUID(uuidString: base)?.uuidString == base && preview.utf8.count <= 64 << 10 &&
            !preview.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            preview.unicodeScalars.allSatisfy {
                $0.value == 9 || $0.value == 10 || $0.properties.generalCategory != .control
            }
    }
}

struct CommentAgentPage: Decodable, Equatable, Sendable {
    let runs: [CommentAgentRun]
    let proposals: [CommentAgentProposal]?

    // A rejection on another device leaves no public comment to wake this panel.
    var refreshInterval: Duration? {
        if runs.contains(where: { $0.status != .failed }) { return .seconds(2) }
        if proposals?.isEmpty == false { return .seconds(30) }
        return nil
    }

    func validate() throws {
        let proposals = proposals ?? []
        guard runs.count <= 64, proposals.count <= 64, runs.allSatisfy(\.isValid) else { throw SyncFailure.invalid }
        var seen = Set(runs.map(\.id))
        guard seen.count == runs.count else { throw SyncFailure.invalid }
        var remaining = 1 << 20
        for proposal in proposals {
            let (next, overflow) = remaining.subtractingReportingOverflow(proposal.preview.utf8.count)
            guard !overflow, next >= 0, proposal.isValid, proposal.hasValidPreview,
                  seen.insert(proposal.id).inserted else { throw SyncFailure.invalid }
            remaining = next
        }
    }
}
