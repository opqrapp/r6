import Foundation

struct CommentMember: Codable, Equatable, Sendable {
    let userID: String
    let email: String

    var isValid: Bool {
        UUID(uuidString: userID)?.uuidString == userID &&
            email.utf8.count <= 512 && email.rangeOfCharacter(from: .controlCharacters) == nil
    }
}

struct MemberDirectory: Decodable, Sendable {
    let members: [CommentMember]

    func validated(for userID: String) throws -> [CommentMember] {
        guard members.count <= 1024, members.allSatisfy(\.isValid),
              Set(members.map(\.userID)).count == members.count,
              members.contains(where: { $0.userID == userID }) else { throw AccountError.invalid }
        return members
    }
}
