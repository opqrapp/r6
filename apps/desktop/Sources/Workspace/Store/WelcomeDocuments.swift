import Foundation

extension WorkspaceStore {
    // Keep the offline starter documents in sync with apps/server/default.go.
    private typealias StarterDocument = (name: String, lines: [(Int, String)])
    private typealias StarterCollection = (name: String, documents: [StarterDocument])
    private static let welcomeCollections: [StarterCollection] = [
        ("노트", [("첫 노트", [(0, "")])]),
        ("스페이서 가이드", [
            ("스페이서 소개", [
                (0, "스페이서에 오신 것을 환영합니다."),
                (0, "조직은 함께 일하는 사람과 작업공간을 묶습니다."),
                (1, "개인 조직의 ‘개인 작업공간’에서 시작합니다."),
                (0, "워크스페이스 안에는 컬렉션이 있고, 컬렉션 안에는 문서가 있습니다."),
                (1, "‘노트’에서 ‘첫 노트’를 열어 생각을 적어 보세요.")
            ]),
            ("개요 작성하기", [
                (0, "이번 주에 해 보고 싶은 일"),
                (1, "아침에 동네 한 바퀴 걷기"),
                (1, "읽고 싶은 책 한 권 고르기"),
                (0, "위 목록의 마지막 줄 끝에서 Return을 눌러 할 일을 추가해 보세요."),
                (0, "Tab으로 들여쓰고 Shift + Tab으로 한 단계 위로 옮겨 보세요."),
                (0, "첫 항목 옆의 화살표를 눌러 목록을 접고 펼쳐 보세요.")
            ]),
            ("회사에서 시작하기", [
                (0, "초대를 받았다면"),
                (1, "조직 관리에서 회사 이름을 확인하고 참여하세요."),
                (1, "회사의 워크스페이스를 열어 업무를 기록하세요."),
                (0, "내 회사에서 시작하려면"),
                (1, "처음 만들어진 ‘내 회사’는 내가 관리하는 별도 조직입니다."),
                (1, "‘회사 작업공간’의 ‘업무’ 컬렉션에서 ‘첫 업무 노트’를 열어 보세요.")
            ])
        ])
    ]

    static let welcomeNames = welcomeCollections.flatMap { [$0.name] + $0.documents.map(\.name) }

    // Sync can deliver different IDs and ordering. Use the starter order only
    // while the original collections and their documents still match.
    static func welcomeOrder(_ entries: [WorkspaceEntry]) -> [WorkspaceEntry]? {
        guard entries.count == welcomeNames.count else { return nil }
        var ordered = [WorkspaceEntry]()
        for collection in welcomeCollections {
            guard let folder = entries.first(where: {
                $0.kind == .folder && $0.parent == nil && $0.name == collection.name && !$0.isPrivateEntry
            }) else { return nil }
            ordered.append(folder)
            for document in collection.documents {
                guard let entry = entries.first(where: {
                    $0.kind == .document && $0.parent == folder.id && $0.name == document.name && !$0.isPrivateEntry
                }) else { return nil }
                ordered.append(entry)
            }
        }
        return ordered
    }

    func createWelcomeDocument() throws {
        try seedCollections(Self.welcomeCollections)
    }

    func createWorkNote() throws {
        try seedCollections([("업무", [("첫 업무 노트", [(0, "")])])])
    }

    private func seedCollections(_ collections: [StarterCollection]) throws {
        try localWrite { edits in
            guard try entries().isEmpty, try syncBinding() == nil else { throw WorkspaceStoreError.conflict }
            for collection in collections {
                let folder = WorkspaceEntry(id: UUID().uuidString, parent: nil, name: collection.name, kind: .folder)
                edits.append(try insert(folder, rows: nil))
                for document in collection.documents {
                    let entry = WorkspaceEntry(id: UUID().uuidString, parent: folder.id, name: document.name,
                                               kind: .document, revision: 1)
                    let rows = document.lines.map { WorkspaceRow(depth: $0.0, content: [.init(type: .text, text: $0.1)]) }
                    edits.append(try insert(entry, rows: rows))
                }
            }
        }
    }
}
