#if !R6_RELEASE
import Foundation

/// A new, unbound workspace for each run. The app and local checks share this fixture.
struct FindExample {
    let store: WorkspaceStore
    let homeID: String
    let titles: [String: String]
    static let query = "검색"
    static let pins = [FindSearch(query: "피드백"), FindSearch(query: "API", options: FindOptions(matchCase: true))]
    static let recent = ["워크스페이스", "한글", "회의"].map { FindSearch(query: $0) }

    init(in root: URL) throws {
        let directory = root.appending(component: ".find-example-" + UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        let store = try WorkspaceStore(url: directory.appending(component: "제품팀.r6workspace"), create: true)
        self.store = store
        let product = try store.create(.folder, name: "제품", parent: nil)
        let research = try store.create(.folder, name: "리서치", parent: nil)
        let development = try store.create(.folder, name: "개발", parent: nil)
        var titles = [String: String]()
        @discardableResult
        func document(_ folder: WorkspaceEntry, _ name: String, _ title: String, _ rows: [WorkspaceRow]) throws -> String {
            let entry = try store.create(.document, name: name, parent: folder.id, rows: rows)
            titles[entry.id] = title
            return entry.id
        }
        func heading(_ text: String) -> WorkspaceRow {
            WorkspaceRow(depth: 0, content: [.init(type: .text, text: text)])
        }
        func row(_ text: String) -> WorkspaceRow {
            WorkspaceRow(depth: 1, content: [.init(type: .text, text: text)])
        }

        homeID = try document(product, "회의록", "디자인 회의", [
            heading("맥"),
            row("검색 범위 정하기"),
            row("기본 범위는 모든 워크스페이스로 둔다."),
            row("마지막으로 선택한 범위를 기억할지 논의한다."),
            heading("웹"),
            row("검색 범위 정하기"),
            row("현재 문서 안에서만 찾을 수 있게 한다."),
            row("필터를 해제해도 입력한 단어를 유지한다."),
            heading("다음 회의"),
            row("프로토타입 피드백 정리"),
            row("사용성 조사 일정 확정")
        ])
        try document(product, "주간 계획", "이번 주 할 일", [
            heading("디자인"),
            row("검색 결과를 한 줄로 표시"),
            row("긴 문장을 어디서 줄일지 정하기"),
            row("댓글과 첨부는 아이콘으로 구분하기"),
            heading("개발"),
            row("키보드 이동 규칙 공유하기"),
            row("한글 입력기로 확인하기"),
            heading("금요일"),
            row("이번 주 작업 회고"),
            row("다음 회의 안건 작성")
        ])
        try document(research, "사용성 조사", "인터뷰 기록", [
            heading("인터뷰"),
            row("최근 검색어는 다섯 개까지"),
            row("짧은 제목은 기억하지만 어느 문서에 적었는지는 잊어요."),
            row("여러 결과를 위아래로 훑어보는 편이에요."),
            heading("관찰"),
            row("메모가 많아질수록 이름이 겹친다."),
            row("꼭 필요한 단서만 보여 주기"),
            heading("후속 질문"),
            row("닫은 뒤 어디로 돌아가야 할까요?")
        ])

        let jisoo = heading("지수")
        let hyunwoo = heading("현우")
        let feedback = try document(research, "피드백", "프로토타입 피드백", [
            jisoo,
            row("입력란을 여는 방식"),
            row("단축키가 익숙하지 않아도 들어갈 수 있어야 한다."),
            hyunwoo,
            row("본문과 목록을 같이 보고 싶어요."),
            heading("반영할 의견"),
            row("배경 대비 조정"),
            row("자동으로 문서를 여는 동작 검토")
        ])
        let comments = try CommentStore(store)
        guard comments.binding == nil else { throw WorkspaceStoreError.conflict }
        for (parent, body) in [(jisoo, "검색창은 항상 열어 둘까요?"), (hyunwoo, "색상이 조금만 더 진하면 좋겠어요.")] {
            let name = parent.navigationTitle
            let segment = CommentSegment(rowID: parent.id, start: 0, quote: name, prefix: "", suffix: "")
            let id = UUID().uuidString
            let operation = CommentOperation(id: id, threadID: id, documentID: feedback,
                                             anchor: CommentAnchor(segments: [segment]), body: body)
            try comments.write(operation, author: CommentMember(userID: comments.userID, email: ""))
        }

        let asset = try Self.emptyAttachment(in: store)
        func attachment(_ name: String) -> WorkspaceRow {
            WorkspaceRow(depth: 1, content: [.init(type: .file, assetID: asset, name: name)])
        }
        try document(product, "자료실", "디자인 자료실", [
            heading("디자인"),
            attachment("통합 검색 시안"),
            row("밝은 화면과 어두운 화면을 함께 검토한다."),
            heading("참고 자료"),
            attachment("패널 너비 비교"),
            row("창을 좁힐 때도 글자가 겹치지 않는지 확인한다.")
        ])
        try document(product, "화면 문구", "화면 문구 정리", [
            heading("빈 화면"),
            row("처음 여는 경우와 조건에 맞지 않는 경우를 구별해 검색 결과가 없을 때의 안내 문구를 다르게 쓴다."),
            row("범위를 넓혀 볼 수 있는 방법을 함께 보여 준다."),
            heading("상태 전환"),
            row("검색 전에는 고정 항목을, 검색 후에는 결과를 표시한다."),
            row("입력한 내용을 지우면 처음 목록으로 돌아간다."),
            heading("오류"),
            row("사용자가 바로 고칠 수 있는 표현을 쓴다.")
        ])
        try document(development, "개발 노트", "편집기 작업 기록", [
            heading("성능"),
            row("검색 속도 측정"),
            row("목록이 늦게 갱신될 때 선택한 항목을 유지한다."),
            heading("맥"),
            row("API 응답 확인"),
            row("macOS에서 키보드 조합 확인"),
            heading("웹"),
            row("api 호출 결과 비교"),
            row("오프라인 상태 기록")
        ])
        self.titles = titles
        assert(titles.count == 7 && titles[homeID] != nil)
    }

    // Even a name-only attachment must refer to a valid asset in a workspace.
    private static func emptyAttachment(in store: WorkspaceStore) throws -> String {
        let file = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString + ".txt")
        try Data().write(to: file, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: file) }
        return try store.importAsset(file)
    }
}
#endif
