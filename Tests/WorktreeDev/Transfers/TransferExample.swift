import Foundation
import CoreGraphics
import CoreText

enum TransferScenario: String {
    case personal, team, organizations, approval, shared, sameTeam

    var sourceIsPersonal: Bool { self == .personal || self == .shared }
    var targetIsPersonal: Bool { self == .team || self == .approval }
    var targetName: String {
        if targetIsPersonal { return "개인 작업공간" }
        switch self {
        case .shared: return "공유 자료"
        case .organizations, .sameTeam: return "제품"
        default: return "기획"
        }
    }

    var hint: String {
        switch self {
        case .approval: "왼쪽에서 요청하고 오른쪽 ‘기획’의 ⋯ → 이동·복사 요청에서 승인하세요."
        case .shared: "외부인과 공간 전체를 공유 중인 대상입니다. 전송이 차단돼요."
        default: "‘함께 이동’이나 ‘함께 복사’를 누르면 가격표 링크가 유지돼요."
        }
    }
}

struct TransferExample: Codable {
    let source: String
    let target: String
    let folder: String
    let guide: String
    let plan: String
    let quote: String
    let prices: String
}

@MainActor
enum TransferSamples {
    static func row(_ text: String) -> WorkspaceRow {
        WorkspaceRow(depth: 0, content: [.init(type: .text, text: text)])
    }

    static func prepare(_ source: OpenWorkspace, target: OpenWorkspace, scenario: TransferScenario) throws -> TransferExample {
        let store = source.store
        let folder = try target.store.create(.folder, name: "자료", parent: nil)
        let guide = try store.create(.document, name: "테스트 방법", parent: nil, rows: [
            row("‘출시안’과 ‘견적.pdf’를 ‘\(scenario.targetName) › 자료’로 드래그하세요."),
            row("⌥를 누른 채 드래그하면 복사합니다. ⌘X 또는 ⌘C 후 ⌘V도 사용할 수 있어요."),
            row(scenario.hint)
        ])
        let group = try store.create(.folder, name: "출시", parent: nil)
        let prices = try store.create(.document, name: "가격표", parent: nil, rows: [
            row("기본 패키지    450,000원"), row("추가 촬영    150,000원")
        ])
        let rows = [
            row("봄 컬렉션 출시안"),
            WorkspaceRow(depth: 0, content: [.init(type: .text, text: "예산 확인  "),
                                              .init(type: .link, fileID: prices.id, name: "가격표")]),
            row("촬영본을 고른 뒤 첫 화면에 반영하기")
        ]
        let plan: WorkspaceEntry
        if scenario.sourceIsPersonal {
            try store.prepareDraftFolder()
            plan = try store.createDraft(name: "출시안", parent: group.id, rows: rows, saved: true)
        } else {
            plan = try store.create(.document, name: "출시안", parent: group.id, rows: rows)
        }
        let quote = try store.create(.file, name: "견적.pdf", parent: group.id, assetID: quoteAsset(in: store))
        _ = try store.create(.document, name: "촬영 메모", parent: group.id, rows: [row("촬영은 금요일 오전 10시에 시작합니다.")])
        return TransferExample(source: source.binding.workspace, target: target.binding.workspace, folder: folder.id,
                               guide: guide.id, plan: plan.id, quote: quote.id, prices: prices.id)
    }

    private static func quoteAsset(in store: WorkspaceStore) throws -> String {
        let file = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString + ".pdf")
        defer { try? FileManager.default.removeItem(at: file) }
        var page = CGRect(x: 0, y: 0, width: 520, height: 520)
        guard let pdf = CGContext(file as CFURL, mediaBox: &page, nil) else { throw SyncFailure.invalid }
        pdf.beginPDFPage(nil)
        func printLine(_ text: String, y: CGFloat, size: CGFloat, bold: Bool = false) {
            let name = bold ? "AppleSDGothicNeo-Bold" : "AppleSDGothicNeo-Regular"
            let font = CTFontCreateWithName(name as CFString, size, nil)
            let label = NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
            pdf.textPosition = CGPoint(x: 42, y: y)
            CTLineDraw(CTLineCreateWithAttributedString(label), pdf)
        }
        printLine("봄 컬렉션 촬영 견적", y: 434, size: 26, bold: true)
        printLine("바다 스튜디오   /   샘플 문서", y: 403, size: 13)
        printLine("기본 패키지                     450,000원", y: 308, size: 17)
        printLine("추가 촬영                        150,000원", y: 266, size: 17)
        pdf.setStrokeColor(red: 0.15, green: 0.4, blue: 0.65, alpha: 1)
        pdf.strokeLineSegments(between: [CGPoint(x: 42, y: 230), CGPoint(x: 478, y: 230)])
        printLine("합계     600,000원", y: 181, size: 21, bold: true)
        pdf.endPDFPage()
        pdf.closePDF()
        guard CGPDFDocument(file as CFURL)?.numberOfPages == 1 else { throw SyncFailure.invalid }
        return try store.importAsset(file)
    }
}
