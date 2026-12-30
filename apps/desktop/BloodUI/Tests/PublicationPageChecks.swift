#if R6_BLOOD_TESTS
import Foundation

func checkPublicationPaging() throws {
    let text = String(repeating: "한글값 👨‍👩‍👧‍👧", count: 430)
    let rows = [PublicationRow(id: "1", depth: 0, content: [.init(type: .text, text: text)]),
                PublicationRow(id: "2", depth: 1, content: [])]
    let preview = PublicationSnapshot(title: "미리보기", source: "", revision: "1", rows: rows, files: [:])
    var cursor = PublicationPage()
    var parts = [String]()
    repeat {
        let page = cursor.lines(preview)
        guard page.lines.count <= 64 else { throw PublicationFailure.conflict }
        parts += page.lines.map(\.text)
        guard page.next != nil else {
            guard page.lines.last?.number == 1 else { throw PublicationFailure.conflict }
            break
        }
        try cursor.advance(preview)
    } while true
    guard !cursor.previous.isEmpty, text.utf8.elementsEqual(parts.joined().utf8) else {
        throw PublicationFailure.conflict
    }
    while !cursor.previous.isEmpty { try cursor.back() }
    guard cursor.position == PublicationPage.Cursor() else { throw PublicationFailure.conflict }
}
#endif
