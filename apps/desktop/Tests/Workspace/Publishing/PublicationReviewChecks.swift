import Foundation

func checkPublicationReview() async throws {
    let oldFile = String(repeating: "a", count: 64)
    let newFile = String(repeating: "b", count: 64)
    let header = PublicationRow(id: UUID().uuidString, depth: 0, content: [.init(type: .text, text: "기존")])
    let item = UUID().uuidString
    let tail = PublicationRow(id: UUID().uuidString, depth: 0, content: [.init(type: .link)])
    let insert = PublicationRow(id: UUID().uuidString, depth: 0, content: [.init(type: .text, text: "추가")])
    func attachment(_ hash: String, depth: Int = 0) -> PublicationRow {
        .init(id: item, depth: depth, content: [.init(type: .file, assetID: hash, name: "기록.pdf")])
    }
    func snapshot(_ rows: [PublicationRow], file: String = oldFile, title: String = "제목",
                  source: String = newFile) throws -> PublicationSnapshot {
        let value = PublicationSnapshot(title: title, source: source, revision: UUID().uuidString,
                                        rows: rows, files: [file: PublicationFile(size: 1024)])
        try value.validate()
        return value
    }

    let posted = try snapshot([header, attachment(oldFile), tail], source: oldFile)
    let first = try await PublicationReview.compare(posted, to: nil)
    precondition(!first.changed && first.changes.isEmpty && first.removedFiles == nil)
    let metadata = try snapshot(posted.rows, source: oldFile)
    let same = try await PublicationReview.compare(metadata, to: posted)
    precondition(!same.changed && same.changes.isEmpty)
    let renamed = try snapshot(posted.rows, title: "새 제목")
    let titleOnly = try await PublicationReview.compare(renamed, to: posted)
    precondition(titleOnly.changed && titleOnly.changes.isEmpty)

    // A replacement can have the same name, size and row ID. Inserting the
    // row ahead of it must not mark the surviving tail as changed.
    let replacement = try snapshot([insert, header, attachment(newFile), tail], file: newFile)
    let updated = try await PublicationReview.compare(replacement, to: posted)
    precondition(updated.changed && updated.changes.count == 2)
    precondition(updated.changes[0].old == nil && updated.changes[0].new == 0)
    precondition(updated.changes[1].old == 1 && updated.changes[1].new == 2)
    precondition(updated.removedFiles?.contains("기록.pdf") == true)

    let nested = try snapshot([header, attachment(oldFile, depth: 1)])
    let deletion = try await PublicationReview.compare(nested, to: posted)
    precondition(deletion.changes.count == 2 && deletion.removedFiles == nil)
    precondition(deletion.changes[0].old == 2 && deletion.changes[0].new == nil)
    precondition(deletion.changes[1].old == 1 && deletion.changes[1].new == 1)
    let reordered = try snapshot([tail, header, attachment(oldFile)])
    let moved = try await PublicationReview.compare(reordered, to: posted)
    precondition(moved.changes.count == 3 && moved.changes.map(\.old) == [2, 0, 1])
}
