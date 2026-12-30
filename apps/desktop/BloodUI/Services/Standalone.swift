import Foundation

// OutlineFiles chooses a private snapshot in Dev and the original URL in production.
@MainActor
final class Standalone {
    static var openFiles = [UInt64: Standalone]()
    private(set) var url: URL?
    var original: Data

    init() throws { original = try Outline().data() }

    init(_ url: URL) throws {
        self.url = url
        original = try Self.read(url)
    }

    static func read(_ url: URL) throws -> Data {
        try WorktreeProfile.checkFile(url)
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard info.isRegularFile == true, let size = info.fileSize, size <= SyncOperation.maxBytes else {
            throw CocoaError(.fileReadTooLarge)
        }
        let data = try Data(contentsOf: url)
        _ = try Outline(data: data)
        return data
    }

    func saveAs(_ path: String, data: Data) throws -> Data {
        guard path.hasPrefix("/"), !path.utf8.contains(0) else { throw CocoaError(.fileWriteInvalidFileName) }
        _ = try Outline(data: data)
        let destination = URL(fileURLWithPath: path)
        // External originals are immutable outside production. Continue in the same
        // private snapshot that re-opening the exported file would have selected.
        let needsCopy = try !OutlineFiles.editsInPlace(destination)
        let copy = try OutlineFiles.export(data, to: destination, continueEditing: needsCopy)
        let next = copy ?? destination
        if let copy, !FileManager.default.fileExists(atPath: copy.path) {
            try data.write(to: copy, options: .withoutOverwriting)
        }
        guard try Self.read(next) == data else { throw CocoaError(.fileWriteUnknown) }
        url = next
        original = data
        return Data(next.lastPathComponent.utf8)
    }

    func perform(_ op: UInt64, data: Data) throws -> Data {
        guard let url else { throw WorkspaceIssue("저장할 위치를 선택하세요.") }
        if op == 38 {
            original = try Self.read(url)
            return original
        }
        _ = try Outline(data: data)
        guard try OutlineFiles.editsInPlace(url), try Self.read(url) == original else {
            throw WorkspaceIssue("다른 곳에서 수정된 파일입니다. 다른 이름으로 저장하거나 저장된 버전을 다시 읽으세요.")
        }
        try data.write(to: url, options: .atomic)
        original = data
        return Data()
    }
}

@MainActor
@_cdecl("dp_open_file")
func desktopOpenFile(_ object: UnsafeRawPointer?) -> UInt64 {
    let service = DesktopService.shared
    do {
        guard let object else {
            let id = service.issueID()
            Standalone.openFiles[id] = try Standalone()
            return id
        }
        let url = Unmanaged<NSURL>.fromOpaque(object).takeUnretainedValue() as URL
        guard url.isFileURL, url.pathExtension.lowercased() == "r6" else { throw CocoaError(.fileReadUnsupportedScheme) }
        _ = try Standalone.read(url)
        let target = try OutlineFiles.editingURL(url)
        if let previous = Standalone.openFiles.first(where: { $0.value.url == target }) { return previous.key }
        let file = try Standalone(target)
        let id = service.issueID()
        Standalone.openFiles[id] = file
        return id
    } catch {
        service.result = Data(error.localizedDescription.utf8)
        return 0
    }
}

@MainActor
@_cdecl("dp_file_editor")
func desktopFileEditor(_ id: UInt64) -> UInt64 {
    guard let file = Standalone.openFiles[id] else { return 0 }
    return Array((file.url?.lastPathComponent ?? "").utf8).withUnsafeBufferPointer { name in
        file.original.withUnsafeBytes { data in
            hg_file_open(id, name.baseAddress, name.count, data.bindMemory(to: UInt8.self).baseAddress, data.count)
        }
    }
}

@MainActor
@_cdecl("dp_close_file")
func desktopCloseFile(_ id: UInt64) { Standalone.openFiles[id] = nil }
