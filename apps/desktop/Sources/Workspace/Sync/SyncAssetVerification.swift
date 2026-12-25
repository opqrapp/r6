import CryptoKit
import Darwin
import Foundation

extension SyncAsset {
    func verify(_ file: URL) throws {
        let fd = open(file.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { throw WorkspaceStoreError.missingAsset }
        let input = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? input.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size == size else {
            throw WorkspaceStoreError.missingAsset
        }
        var remaining = size
        var digest = SHA256()
        while let chunk = try input.read(upToCount: 1 << 20), !chunk.isEmpty {
            try Task.checkCancellation()
            let (next, overflow) = remaining.subtractingReportingOverflow(Int64(chunk.count))
            guard !overflow, next >= 0 else { throw WorkspaceStoreError.missingAsset }
            remaining = next
            digest.update(data: chunk)
        }
        let actual = digest.finalize().map { String(format: "%02x", $0) }.joined()
        guard remaining == 0, actual == hash else { throw WorkspaceStoreError.missingAsset }
    }

    func verifyExisting(_ file: URL) async throws {
        try verify(file)
    }
}
