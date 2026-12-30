import Foundation
import ImageIO

/// The current library owns one small in-memory thumbnail. Blood only sees a
/// non-reused texture key, so switching accounts cannot reuse a former image.
@MainActor
final class DesktopPortrait {
    private weak var library: WorkspaceLibrary?
    private var source: GoogleProfilePicture?
    private var loading: Task<Void, Never>?
    private var image: CGImage?
    private(set) var key: UInt64 = 0

    func clear() {
        loading?.cancel()
        loading = nil
        library = nil
        source = nil
        image = nil
        key = 0
    }

    func update(_ current: WorkspaceLibrary, service: DesktopService) {
        let picture = current.api.googleProfile?.picture.flatMap(GoogleProfilePicture.init)
        if library !== current || picture != source { clear() }
        guard let picture, loading == nil, image == nil,
              WorktreeProfile.current?.isSync != false else { return }
        library = current
        source = picture
        loading = Task { [weak self, weak current, weak service] in
            let raw = await picture.load()
            guard !Task.isCancelled, let self, let service, let current,
                  library === current, source == picture else { return }
            loading = nil
            guard service.library === current, service.api == current.api,
                  let raw, let circle = Self.crop(raw) else { return }
            image = circle
            key = service.issueID()
        }
    }

    func thumbnail(_ requested: UInt64, in current: WorkspaceLibrary?) -> CGImage? {
        guard let current, current === library, requested != 0, requested == key else { return nil }
        return image
    }

    static func crop(_ image: CGImage) -> CGImage? {
        let side = min(image.width, image.height)
        guard side > 0, max(image.width, image.height) <= 96,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: 96, height: 96, bitsPerComponent: 8,
                                      bytesPerRow: 384, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: 96, height: 96)
        context.addEllipse(in: bounds)
        context.clip()
        let scale = CGFloat(96) / CGFloat(side)
        let w = CGFloat(image.width) * scale
        let h = CGFloat(image.height) * scale
        context.draw(image, in: CGRect(x: (96 - w) / 2, y: (96 - h) / 2, width: w, height: h))
        return context.makeImage()
    }
}
