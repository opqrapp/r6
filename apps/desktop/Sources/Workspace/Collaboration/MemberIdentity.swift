import Foundation

// A short label is for display only. Actions always carry the full account or organization ID.
func shortID(_ id: String, among ids: [String]) -> String {
    var length = 6
    for other in ids where other != id {
        while length < id.count && other.hasPrefix(id.prefix(length)) {
            length += 1
        }
    }
    return String(id.prefix(length))
}

protocol MemberIdentity {
    var userID: String { get }
    var email: String { get }
}

extension OrganizationMember: MemberIdentity {}
extension ShareMember: MemberIdentity {}
extension CommentMember: MemberIdentity {}

extension MemberIdentity {
    func accountLabel(in members: [Self], email: String? = nil) -> String {
        let address = email ?? self.email
        let matches = members.filter {
            $0.userID != userID && $0.email.caseInsensitiveCompare(address) == .orderedSame
        }
        guard !matches.isEmpty else { return address }
        return "\(address) · \(shortID(userID, among: matches.map(\.userID)))"
    }
}
