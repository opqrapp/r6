import Foundation

@MainActor
func checkWorkspaceTokenRollback() throws {
    let workspace = WorkspaceContent()
    let existing = WorkspacePart(type: .image, assetID: "기존", width: 64)
    let changed = WorkspacePart(type: .image, assetID: "기존", width: 120)
    let link = WorkspacePart(type: .link, fileID: "링크")
    // Reserve all but two of the 6,400 symbols, including an existing attachment.
    var source = String.UnicodeScalarView()
    for scalar in 0xe000...0xf8fc { source.append(Unicode.Scalar(scalar)!) }
    let original = [existing, WorkspacePart(type: .text, text: String(source))]
    let previous = try workspace.encode(original)
    func expectFull(_ operation: () throws -> String) throws {
        do {
            _ = try operation()
            preconditionFailure("첨부 문자 제한을 초과했지만 입력이 허용됨")
        } catch is WorkspaceIssue {}
    }

    let first = WorkspacePart(type: .text, text: "\u{f8fd}")
    let second = WorkspacePart(type: .text, text: "\u{f8fe}")
    try expectFull { try workspace.encode([first, changed, link]) }
    try expectFull { try workspace.literal("\u{f8fd}\u{f8fe}\u{f8ff}") }

    let added = try workspace.encode([link, second])
    precondition(workspace.parts(in: added) == [link, second])
    precondition(workspace.parts(in: previous) == original)
    // A discarded lookup must not alias a later token that reused the same number.
    try expectFull { try workspace.encode([changed]) }
    try expectFull { try workspace.literal("\u{f8fd}") }
    let repeated = try workspace.encode(original)
    precondition(previous.utf8.elementsEqual(repeated.utf8))
}
