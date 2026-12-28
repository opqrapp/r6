import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

func clipboardImageData(_ type: UTType, count: Int = 1) -> Data {
    let context = CGContext(data: nil, width: 3, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    let image = context.makeImage()!
    let data = NSMutableData()
    let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, count, nil)!
    for _ in 0..<count { CGImageDestinationAddImage(destination, image, nil) }
    precondition(CGImageDestinationFinalize(destination))
    return data as Data
}

@MainActor
func checkClipboardImageStore() async throws {
    let fixture = try SyncServerFixture()
    defer { fixture.cleanUp() }
    let store = try fixture.store("클립보드 이미지")
    let assets = store.url.appending(component: "assets")
    let png = clipboardImageData(.png)
    let cancelled = Task { try await store.importClipboardImage(png, type: .png) }
    cancelled.cancel()
    do {
        _ = try await cancelled.value
        preconditionFailure("취소한 이미지를 등록했습니다.")
    } catch is CancellationError {}
    do {
        _ = try await store.importClipboardImage(png, type: .png) { false }
        preconditionFailure("대상이 바뀐 뒤 이미지를 등록했습니다.")
    } catch is CancellationError {}

    for (data, type) in [(Data(), UTType.png), (png, .tiff), (png.dropLast(), .png),
                         (clipboardImageData(.jpeg).dropLast(), .jpeg), (clipboardImageData(.tiff, count: 2), .tiff)] {
        do {
            _ = try await store.importClipboardImage(data, type: type)
            preconditionFailure("잘못된 이미지를 등록했습니다.")
        } catch is WorkspaceIssue {}
    }
    let files = try FileManager.default.contentsOfDirectory(atPath: assets.path)
    let count = try store.db.one("SELECT count(*) FROM assets") { try $0.number(0) }
    precondition(files.isEmpty && count == 0)

    var ids = Set<String>()
    for (type, ext) in [(UTType.png, "png"), (.jpeg, "jpg"), (.tiff, "tiff")] {
        let data = clipboardImageData(type)
        let part = try await store.importClipboardImage(data, type: type)
        guard let id = part.assetID else { preconditionFailure("원본이 없는 이미지입니다.") }
        let duplicate = try await store.importClipboardImage(data, type: type)
        let original = try Data(contentsOf: store.assetURL(id))
        let format = try store.assetFormat(id)
        precondition(part == WorkspacePart(type: .image, assetID: id, name: "붙여넣은 이미지." + ext))
        precondition(duplicate == part && original == data && format == type.preferredMIMEType)
        ids.insert(id)
    }
    let stored = try FileManager.default.contentsOfDirectory(atPath: assets.path)
    let entries = try store.entries()
    precondition(entries.isEmpty && ids.count == 3 && Set(stored) == ids)

    let photo = try await store.importClipboardImage(png, type: .png)
    let row = WorkspaceRow(depth: 0, content: [photo])
    let doc = try store.create(.document, name: "캡처", parent: nil, rows: [row])
    try store.enableSync(server: AppChannel.dev.server, workspace: store.id, publish: true)
    let reopened = try WorkspaceStore(url: store.url, create: false)
    let loaded = try reopened.load(doc.id)
    guard let payload = try reopened.pendingSync() else { throw SyncFailure.invalid }
    let operation = try SyncOperation.decode(payload)
    precondition(loaded.rows == [row] && operation.assets.count == 1)
    let asset = operation.assets[0]
    let local = try reopened.syncAssetURL(asset)
    precondition(asset.format == "image/png" && local?.lastPathComponent == photo.assetID)
    print("클립보드 이미지 원본 보존, 중복 제거, 손상·다중 이미지 거부와 취소 정리 통과")
}
