import Foundation
import ImageIO
import UniformTypeIdentifiers

func checkAccountBadge() {
    let suite = "r6.accountBadgeTests." + UUID().uuidString
    let db = UserDefaults(suiteName: suite)!
    defer { db.removePersistentDomain(forName: suite) }
    let profile = AccountProfile(userID: UUID().uuidString, email: "me@example.invalid",
                                 personalOrganizationID: "", organizations: [])
    func badge(_ name: String?, _ picture: String? = nil, server: String = "local") -> AccountBadge {
        let google = GoogleProfile(name: name, picture: picture)
        return AccountBadge(profile: profile, server: server, google: google, defaults: db)
    }
    let url = "https://lh3.googleusercontent.com/a-/example=s96-c"
    let google = badge("  홍길동 ", url)
    precondition(google.name == "홍길동" && google.initial == "홍")
    precondition(google.picture?.url.absoluteString == url)
    precondition(badge("여울").initial == "여" && badge("여울").picture == nil)
    precondition(badge("  ").initial == "M" && badge(nil).name == "me")
    for value in ["", "http://lh3.googleusercontent.com/a", "https://lh3.googleusercontent.com.example.org/a",
                  "https://name@lh3.googleusercontent.com/a", "https://lh3.googleusercontent.com:8443/a",
                  "file:///local", "https://example.invalid/avatar"] {
        let item = badge("이름", value)
        precondition(item.picture == nil && item.initial == "이")
    }
    db.set(["name": "지우", "usesInitial": true], forKey: google.key)
    precondition(badge("홍길동", url).picture == google.picture && badge("홍길동").initial == "지")
    google.save(name: " 여울 ", defaults: db)
    google.save(name: " ", defaults: db)
    precondition(badge("홍길동", url).name == "여울" && badge("홍길동", url).picture == google.picture)
    precondition(badge("홍길동", server: "other").initial == "홍")

    let data = NSMutableData()
    let output = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
    let canvas = CGContext(data: nil, width: 192, height: 128, bitsPerComponent: 8, bytesPerRow: 0,
                           space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    CGImageDestinationAddImage(output, canvas.makeImage()!, nil)
    precondition(CGImageDestinationFinalize(output))
    let image = GoogleProfilePicture.thumbnail(data as Data)
    precondition(image?.width == 96 && image?.height == 64)
    precondition(GoogleProfilePicture.thumbnail(Data("invalid".utf8)) == nil)
    precondition(GoogleProfilePicture.thumbnail(Data(count: AccountHTTP.limit + 1)) == nil)
}
