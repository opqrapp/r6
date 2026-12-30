#if R6_BLOOD_TESTS
import Foundation
import CoreGraphics

extension ServiceChecks {
    func checkLoginAndPortrait() throws {
        let login = DesktopLogin()
        var status = ""
        login.report = { text, _ in status = text }
        login.show()
        try check(!status.isEmpty && login.prompt?.busy == false)
        login.update("브라우저 대기", busy: true, cancellable: true, local: false)
        try check(login.prompt?.busy == true && login.prompt?.cancellable == true)
        login.update("로컬 오류", busy: false, cancellable: true, local: true)
        login.show()
        try check(status == "로컬 오류" && login.prompt?.local == true)
        login.hide()
        try check(login.prompt == nil)
        login.update("로그아웃 중", busy: true, cancellable: false, local: false)
        login.show()
        try check(login.prompt?.cancellable == false && status == "로그아웃 중")

        let space = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: 80, height: 40, bitsPerComponent: 8,
                                  bytesPerRow: 320, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw WorkspaceIssue("프로필 테스트 이미지 생성 실패")
        }
        ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        ctx.fill(CGRect(x: 20, y: 0, width: 40, height: 40))
        guard let source = ctx.makeImage(), let image = DesktopPortrait.crop(source),
              let bytes = image.dataProvider?.data, let data = CFDataGetBytePtr(bytes),
              CFDataGetLength(bytes) >= 96 * 384, image.bytesPerRow == 384,
              image.width == 96, image.height == 96 else {
            throw WorkspaceIssue("원형 프로필 생성 실패")
        }
        try check(data[3] == 0 && data[48 * 384 + 4 * 10 + 3] == 255)
        let portrait = DesktopPortrait()
        portrait.clear()
        try check(portrait.key == 0 && portrait.thumbnail(1, in: nil) == nil)
    }
}
#endif
