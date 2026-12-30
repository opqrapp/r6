import Foundation
import ImageIO

// No URL or workspace asset ID crosses into the document, clipboard or
// drawing commands. Dropping the open document also drops its lookup table.
struct DesktopPicture: Encodable {
    let document, key: UInt64
    let width, height, preferred: Int
    let caption: String
}

extension DesktopService {
    func picture(_ part: WorkspacePart, document: DesktopDocument, id: UInt64,
                 scalar: UInt32, store: WorkspaceStore) -> DesktopPicture? {
        guard part.type == .image, let asset = part.assetID else { return nil }
        if let cached = document.pictures[scalar] { return cached }
        guard let url = try? store.assetURL(asset),
              let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let x = info[kCGImagePropertyPixelWidth] as? Int, (1...100_000).contains(x),
              let y = info[kCGImagePropertyPixelHeight] as? Int, (1...100_000).contains(y),
              x * y <= 128_000_000 else { return nil }
        let rotated = (5...8).contains(info[kCGImagePropertyOrientation] as? Int ?? 1)
        let picture = DesktopPicture(document: id, key: issueID(), width: rotated ? y : x,
                                     height: rotated ? x : y, preferred: part.width ?? 0, caption: part.caption ?? "")
        document.pictures[scalar] = picture
        return picture
    }

    func thumbnail(document id: UInt64, key: UInt64) throws -> CGImage? {
        if let session = try? finding.session(ticket: id, revision: library?.accessRevision ?? 0) {
            guard let assets = session.assets, let asset = assets.ids[key] else { return nil }
            return try thumbnail(at: assets.store.assetURL(asset))
        }
        let cached = try backgroundSpace(for: id)
        let item = try cached?.entry(id) ?? entry(id)
        guard let document = (cached?.tabs ?? tabs).documents[item.id], document.revision == item.revision,
              let index = document.pictures.first(where: { $0.value.key == key })?.key,
              let scalar = Unicode.Scalar(index),
              let part = document.content.parts(in: String(scalar)).first, part.type == .image,
              let asset = part.assetID else { return nil }
        let original = try cached?.store(for: item) ?? documentStore(item)
        return try thumbnail(at: original.assetURL(asset))
    }

    private func thumbnail(at url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 960,
            kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary)
    }
}

@MainActor
@_cdecl("dp_thumbnail")
func desktopThumbnail(_ document: UInt64, _ key: UInt64) -> UnsafeMutableRawPointer? {
    let service = DesktopService.shared
    let image: CGImage?
    if document != 0 {
        image = try? service.thumbnail(document: document, key: key)
    } else if key == UInt64.max {
        image = DesktopLogin.signInImage
    } else {
        guard let api = service.api, api == service.library?.api else { return nil }
        image = service.portrait.thumbnail(key, in: service.library)
    }
    guard let image else { return nil }
    return Unmanaged.passRetained(image).toOpaque()
}
