import CryptoKit
import Foundation

/// External originals belong to the released app. Other channels only edit their own snapshots.
enum OutlineFiles {
    static func editsInPlace(_ url: URL) throws -> Bool {
        try WorktreeProfile.checkFile(url) || AppChannel.current == .prod
    }

    static func isRecovery(_ url: URL) -> Bool {
        let parent = url.deletingLastPathComponent().resolvingSymlinksInPath().pathComponents
        return FileManager.default.urls(for: .autosavedInformationDirectory, in: .userDomainMask).contains {
            parent.starts(with: $0.resolvingSymlinksInPath().pathComponents)
        }
    }

    // The same revision reopens its private copy. Renaming or editing the original starts a new one.
    private static func destination(_ original: URL, data: Data) throws -> URL {
        let parent = original.deletingLastPathComponent().resolvingSymlinksInPath()
        let path = parent.appending(component: original.lastPathComponent).path
        var hash = SHA256()
        hash.update(data: Data((path + "\0").utf8))
        hash.update(data: data)
        let key = hash.finalize().map { String(format: "%02x", $0) }.joined()
        let folder = try WorktreeProfile.outlineDirectory().appending(component: key, directoryHint: .isDirectory)
        let copy = try AppStorage.prepare(folder).appending(component: original.lastPathComponent)
        guard try WorktreeProfile.checkFile(copy) else { throw CocoaError(.fileReadNoPermission) }
        return copy
    }

    @MainActor static func editingURL(_ source: URL, original: URL? = nil) throws -> URL {
        if try editsInPlace(source) { return source }
        let name = original ?? source
        guard name.pathExtension.lowercased() == "r6",
              try source.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let data = try Data(contentsOf: source, options: .mappedIfSafe)
        _ = try Outline(data: data)
        let copy = try destination(name, data: data)
        if !FileManager.default.fileExists(atPath: copy.path) {
            try data.write(to: copy, options: .withoutOverwriting)
        }
        return copy
    }

    @MainActor static func restoring(target: URL?, source: URL) throws -> (target: URL?, source: URL) {
        let canEditSource = try editsInPlace(source) || isRecovery(source)
        if let target {
            if try editsInPlace(target), canEditSource { return (target, source) }
        } else if canEditSource { return (nil, source) }
        // An older build may have saved an external URL as its autosave target.
        let copy = try editingURL(source, original: target)
        return (copy, copy)
    }

    static func export(_ data: Data, to url: URL, continueEditing: Bool) throws -> URL? {
        try WorktreeProfile.checkFile(url)
        guard url.pathExtension.lowercased() == "r6" else { throw CocoaError(.fileWriteInvalidFileName) }
        guard !FileManager.default.fileExists(atPath: url.path) else { throw CocoaError(.fileWriteFileExists) }
        let copy = continueEditing ? try destination(url, data: data) : nil
        if let copy, FileManager.default.fileExists(atPath: copy.path),
           try Data(contentsOf: copy, options: .mappedIfSafe) != data {
            throw WorkspaceIssue("이 위치에 이미 편집한 사본이 있습니다. 다른 이름으로 저장하세요.")
        }
        try data.write(to: url, options: .withoutOverwriting)
        return copy
    }
}
