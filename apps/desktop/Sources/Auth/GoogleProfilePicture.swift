import Foundation
import ImageIO
import UniformTypeIdentifiers

struct GoogleProfilePicture: Equatable, Sendable {
    let url: URL

    init?(_ address: String) {
        guard address.utf8.count <= 2048, let url = URL(string: address, encodingInvalidCharacters: false),
              url.scheme?.lowercased() == "https", url.port == nil || url.port == 443,
              url.user() == nil, url.password() == nil, url.fragment() == nil,
              url.host()?.lowercased().wholeMatch(of: /lh[0-9]+\.googleusercontent\.com/) != nil,
              !url.path().isEmpty else { return nil }
        self.url = url
    }

    func load() async -> CGImage? {
        guard let data = try? await AccountHTTP.photo(self), !Task.isCancelled else { return nil }
        return Self.thumbnail(data)
    }

    static func thumbnail(_ data: Data) -> CGImage? {
        guard data.count <= AccountHTTP.limit, let source = CGImageSourceCreateWithData(data as CFData, nil),
              let identifier = CGImageSourceGetType(source) as String?, let type = UTType(identifier),
              [.jpeg, .png, .webP, .gif].contains(type),
              CGImageSourceGetStatus(source) == .statusComplete,
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? Int, (1...4096).contains(width),
              let height = info[kCGImagePropertyPixelHeight] as? Int, (1...4096).contains(height)
        else { return nil }
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: 96
        ] as CFDictionary
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options),
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else { return nil }
        return image
    }
}
