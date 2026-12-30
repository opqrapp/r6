import Foundation
import UniformTypeIdentifiers

// Image bytes travel directly from AppKit to the workspace's checked importer.
// The Blood editor only accepts a one-use ticket for the same document revision.
@MainActor
final class ClipboardPicture {
    private static var pending = [UInt64: ClipboardPicture]()
    private let id: UInt64
    private let item: WorkspaceEntry
    private let document: DesktopDocument
    private let store: WorkspaceStore
    private let lease: WorkspaceLease?
    private var task: Task<Void, Never>?
    private var part: WorkspacePart?

    init(id: UInt64, service: DesktopService) throws {
        self.id = id
        item = try service.entry(id)
        store = try service.documentStore(item, write: true)
        lease = service.opened?.lease
        guard let owner = service.documents[item.id], item.revision == owner.revision else {
            throw WorkspaceStoreError.conflict
        }
        document = owner
    }

    private func current(_ service: DesktopService) -> Bool {
        guard service.documents[item.id] === document, document.revision == item.revision,
              let entry = try? service.entry(id), item == entry,
              let editor = try? service.documentStore(entry, write: true) else { return false }
        return editor.id == store.id
    }

    func begin(_ data: Data, type: UTType, completion: @escaping (UInt64, NSString?) -> Void) -> UInt64 {
        let service = DesktopService.shared
        let ticket = service.issueID()
        Self.pending[ticket] = self
        task = Task {
            defer { Self.pending[ticket] = nil; task = nil }
            do {
                let prepared = try await store.importClipboardImage(data, type: type) { self.current(service) }
                try Task.checkCancellation()
                guard current(service) else { throw WorkspaceStoreError.conflict }
                part = prepared
                completion(ticket, nil)
            } catch {
                if !Task.isCancelled { completion(ticket, error.localizedDescription as NSString) }
            }
        }
        return ticket
    }

    static func token(_ ticket: UInt64, id: UInt64) throws -> Data {
        guard let job = pending[ticket], job.id == id, let part = job.part, job.current(.shared) else {
            throw WorkspaceStoreError.conflict
        }
        job.part = nil
        return try Data(job.document.content.encode([part]).utf8)
    }

    static func cancel(_ ticket: UInt64) {
        pending.removeValue(forKey: ticket)?.task?.cancel()
    }
}

@MainActor
@_cdecl("dp_begin_image_paste")
func beginImagePaste(_ id: UInt64, _ object: UnsafeRawPointer, _ identifier: UnsafeRawPointer,
                     _ callback: @escaping @convention(block) (UInt64, NSString?) -> Void) -> UInt64 {
    let data = Unmanaged<NSData>.fromOpaque(object).takeUnretainedValue() as Data
    let name = Unmanaged<NSString>.fromOpaque(identifier).takeUnretainedValue() as String
    guard !data.isEmpty, data.count <= SyncAsset.maxSize, let format = UTType(name),
          [.png, .jpeg, .tiff].contains(format),
          let job = try? ClipboardPicture(id: id, service: .shared) else { return 0 }
    return job.begin(data, type: format, completion: callback)
}

@MainActor
@_cdecl("dp_cancel_image_paste")
func cancelImagePaste(_ ticket: UInt64) {
    ClipboardPicture.cancel(ticket)
}
