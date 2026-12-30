import Foundation

extension DesktopService {
    private struct Insertion: Decodable {
        let start: Int
        let len: Int
        let value: String
    }

    struct Token: Encodable {
        let scalar: UInt32
        let name: String
        let kind: Int
        let target: UInt64
        let session: UInt64
        let audio: Bool
        let preferred: Int
        let caption: String
        let image: DesktopPicture?
    }

    private struct Inserted: Encodable {
        let body: String
        let catalog: String
        let selected: UInt64
    }

    func links(_ op: UInt64, id: UInt64, parent: UInt64, data: Data) throws -> Data {
        if op == 31, let space = try backgroundSpace(for: id) {
            let item = try space.entry(id)
            guard let document = space.tabs.documents[item.id], document.revision == item.revision else {
                throw WorkspaceStoreError.conflict
            }
            return try tokens(in: document, id: id, store: space.store(for: item), background: space)
        }
        let source = try entry(id)
        let store = try documentStore(source, write: op != 31 && op != 35)
        guard let document = documents[source.id], document.revision == source.revision else {
            throw WorkspaceStoreError.conflict
        }
        switch op {
        case 30, 32:
            let insertion = try JSONDecoder().decode(Insertion.self, from: data)
            return try insert(insertion, in: document, row: parent, item: source, store: store, page: op == 30)
        case 31: return try tokens(in: document, id: id, store: store)
        case 33, 34:
            guard let row = UInt64(try decoded(data)), let uuid = document.content.ids[row] else {
                throw WorkspaceStoreError.invalidRows
            }
            return try transfer(uuid, from: source, to: parent, copy: op == 34)
        case 35:
            guard let code = UInt32(exactly: parent), (0xe000...0xf8ff).contains(code),
                  let scalar = Unicode.Scalar(code), let part = document.content.parts(in: String(scalar)).first,
                  document.tree.rows.contains(where: {
                      $0.text.unicodeScalars.contains(scalar)
                  }) else { throw WorkspaceStoreError.missingAsset }
            return try previewPart(part, source: source, document: document, scalar: code, store: store)
        case 36:
            return try editAttachment(data, document: document, source: source, row: parent, store: store)
        default: throw WorkspaceStoreError.invalidEntry
        }
    }

    func attachmentToken(_ id: UInt64, path: String) throws -> Data {
        let item = try entry(id)
        let store = try documentStore(item, write: true)
        guard let document = documents[item.id], document.revision == item.revision else {
            throw WorkspaceStoreError.conflict
        }
        let part = try attachmentPart(path, in: store)
        return try Data(document.content.encode([part]).utf8)
    }

    private func attachmentPart(_ name: String, in store: WorkspaceStore) throws -> WorkspacePart {
        guard name.hasPrefix("/"), !name.utf8.contains(0) else { throw WorkspaceStoreError.invalidEntry }
        let file = URL(fileURLWithPath: name)
        let asset = try store.importAsset(file)
        return try attachmentPart(asset: asset, name: file.lastPathComponent, in: store)
    }

    func attachmentPart(asset: String, name: String, in store: WorkspaceStore) throws -> WorkspacePart {
        let mime = try store.assetFormat(asset)
        let kind: WorkspacePart.Kind = mime.hasPrefix("image/") ? .image : mime.hasPrefix("audio/") ? .audio : .file
        return WorkspacePart(type: kind, assetID: asset, name: name)
    }

    private func insert(_ input: Insertion, in document: DesktopDocument, row: UInt64,
                        item: WorkspaceEntry, store: WorkspaceStore, page: Bool) throws -> Data {
        let outline = try document.tree.copying()
        guard let index = outline.rows.firstIndex(where: { $0.id == row }) else {
            throw WorkspaceStoreError.invalidRows
        }
        let text = outline.rows[index].text
        guard (0...text.utf16.count).contains(input.start),
              (0...(text.utf16.count - input.start)).contains(input.len) else { throw WorkspaceStoreError.invalidRows }
        let selection = NSRange(location: input.start, length: input.len)
        guard let range = Range(selection, in: text) else { throw WorkspaceStoreError.invalidRows }
        let name = input.value
        func save(_ token: String, creating newPage: WorkspaceEntry? = nil) throws {
            try outline.setText(text.replacingCharacters(in: range, with: token), at: index, replacing: selection)
            let data = try outline.data()
            let updated = try document.content.export.row(outline.rows[index])
            let request = WorkspaceSaveRequest(id: item.id, revision: document.revision, changes: .content([updated]))
            let receipt = try store.save(request, creating: newPage)
            document.install(outline, bytes: data, revision: receipt.revision)
        }

        let selected: UInt64
        if page {
            let main = try requireStore(organize: true)
            guard item.parent != nil else {
                throw WorkspaceIssue("컬렉션 안의 문서에서 새 페이지를 만들 수 있습니다.")
            }
            guard name.count <= 255, !name.contains(where: \.isNewline),
                  input.len == 0 || "/page".hasPrefix(text[range].lowercased()) else {
                throw WorkspaceIssue("페이지 제목 또는 /page 위치를 다시 확인하세요.")
            }
            try WorkspaceStore.validateName(name, parent: item.parent, in: main.explorerEntries())
            let page = WorkspaceEntry(id: UUID().uuidString, parent: item.isPrivateEntry ? nil : item.parent,
                                      name: name, kind: .document, revision: 1,
                                      visibility: item.isPrivateEntry ? .personal : .workspace)
            // The page row and the source link commit in the same SQLite transaction.
            try document.content.withPageLink(to: page.id) { token in try save(token, creating: page) }
            selected = number(page.id)
        } else {
            let part = try attachmentPart(name, in: store)
            try save(document.content.encode([part]))
            selected = number(item.id)
        }
        if item.isPrivateEntry { privateSpace?.privateSync.wake() }
        let result = try Inserted(body: decoded(document.bytes), catalog: decoded(catalog(selected: selected)),
                                  selected: selected)
        return try JSONEncoder().encode(result)
    }

    private func tokens(in document: DesktopDocument, id: UInt64, store: WorkspaceStore,
                        background: BackgroundSpace? = nil) throws -> Data {
        let source = try background?.workspace.store ?? requireStore()
        let tokens = try tokenLabels(in: document, id: id, store: store, workspace: source, background: background)
        return try JSONEncoder().encode(tokens)
    }

    func tokenLabels(in document: DesktopDocument, id: UInt64, store: WorkspaceStore,
                     workspace: WorkspaceStore, background: BackgroundSpace? = nil,
                     readOnly: Bool = false) throws -> [Token] {
        let items = try workspace.explorerEntries()
        let index = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        if document.session == 0 { document.session = issueID() }
        var tokens = [Token]()
        var seen = Set<Unicode.Scalar>()
        for row in document.tree.rows {
            for scalar in row.text.unicodeScalars where (0xe000...0xf8ff).contains(scalar.value) {
                guard seen.insert(scalar).inserted,
                      let part = document.content.parts(in: String(scalar)).first else { continue }
                let link = part.fileID.flatMap { index[$0] }
                let kind: Int
                if part.type == .text { kind = 4 }
                else if part.type == .link { kind = link?.kind == .file ? 2 : 1 }
                else { kind = 3 }
                let name = (kind == 2 ? part.name : nil) ?? link?.name ?? part.text ?? part.name ?? "첨부"
                let image = picture(part, document: document, id: id, scalar: scalar.value, store: store)
                let target = link.map { item -> UInt64 in
                    if readOnly { return 0 }
                    guard let background else { return number(item.id) }
                    if let value = background.tabs.identifiers[item.id] { return value }
                    let value = issueID()
                    background.tabs.identifiers[item.id] = value
                    background.tabs.keys[value] = item.id
                    return value
                } ?? 0
                tokens.append(Token(scalar: scalar.value, name: name, kind: kind,
                                    target: target, session: document.session, audio: part.type == .audio,
                                    preferred: part.width ?? 0, caption: part.caption ?? "", image: image))
            }
        }
        document.pictures = document.pictures.filter { key, _ in
            Unicode.Scalar(key).map { seen.contains($0) } ?? false
        }
        return tokens
    }

    private func transfer(_ row: String, from source: WorkspaceEntry, to target: UInt64, copy: Bool) throws -> Data {
        _ = try requireStore(organize: true)
        let destination = try entry(target)
        guard source.id != destination.id, source.isPrivateEntry == destination.isPrivateEntry else {
            throw WorkspaceIssue("같은 공개 범위의 다른 문서를 선택하세요.")
        }
        if let cached = documents[destination.id], cached.revision != destination.revision {
            throw WorkspaceStoreError.conflict
        }
        let store = try documentStore(destination, write: true)
        try store.transfer(row: row, from: source.id, revision: source.revision,
                           to: destination.id, targetRevision: destination.revision, copy: copy) { rows in
            _ = try WorkspaceContent().load(rows)
        }
        if source.isPrivateEntry { privateSpace?.privateSync.wake() }
        return try catalog(selected: target)
    }
}
