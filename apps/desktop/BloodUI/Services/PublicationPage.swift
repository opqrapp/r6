import Foundation

// Bound the response even for a publication with one extremely long row.
// A continuation is a character boundary in the review, never a byte slice.
struct PublicationPage {
    struct Cursor: Equatable {
        var row = 0
        var character = 0
    }

    var position = Cursor()
    private(set) var previous = [Cursor]()

    mutating func advance(_ preview: PublicationSnapshot) throws {
        guard let next = lines(preview).next else { throw PublicationFailure.conflict }
        previous.append(position)
        position = next
    }

    mutating func back() throws {
        guard let last = previous.popLast() else { throw PublicationFailure.conflict }
        position = last
    }

    struct Line {
        let number: Int
        let text: String
        let continuation: Bool
    }

    func lines(_ preview: PublicationSnapshot) -> (lines: [Line], next: Cursor?) {
        var cursor = position
        var lines = [Line]()
        while cursor.row < preview.rows.count && lines.count < 64 {
            let row = preview.rows[cursor.row]
            let text = row.content.map { part -> String in
                switch part.type {
                case .style: return ""
                case .text: return part.text ?? ""
                case .link: return part.name ?? part.text ?? "[링크]"
                default: return [part.name, part.caption].compactMap { $0 }.joined(separator: " · ")
                }
            }.joined()
            var tail = text.dropFirst(cursor.character)
            repeat {
                let chunk = tail.prefix(12)
                lines.append(Line(number: cursor.row, text: String(chunk), continuation: cursor.character != 0))
                tail = tail.dropFirst(chunk.count)
                cursor.character += chunk.count
            } while !tail.isEmpty && lines.count < 64
            if tail.isEmpty {
                cursor.row += 1
                cursor.character = 0
            }
        }
        return (lines, cursor.row == preview.rows.count ? nil : cursor)
    }

    func rows(_ review: PublicationReview, posted: Bool, key: UInt64) -> [DesktopRow] {
        let preview = posted ? review.posted ?? review.current : review.current
        let changed = Set(review.changes.compactMap { posted ? $0.old : $0.new })
        let page = lines(preview)
        var rows = [DesktopRow(posted ? "게시본 미리보기" : "현재 원본 미리보기", preview.title)]
        if !previous.isEmpty { rows.append(DesktopRow("이전 내용", op: 249, a: key)) }
        for line in page.lines {
            let row = preview.rows[line.number]
            let mark = changed.contains(line.number) ? " · 변경" : ""
            let suffix = line.continuation ? " · 계속" : ""
            let description = "\(line.number + 1)행 · 깊이 \(row.depth)" + mark + suffix
            rows.append(DesktopRow(line.text.isEmpty ? " " : line.text, description))
        }
        if page.next != nil { rows.append(DesktopRow("다음 내용", op: 248, a: key)) }
        return rows
    }
}
