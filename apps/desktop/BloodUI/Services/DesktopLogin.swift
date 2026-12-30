import Foundation
import ImageIO

// Preserve the distinction between a prompt first shown without an update
// and a prompt shown after a login error or non-cancellable logout.
@MainActor
final class DesktopLogin: AuthPrompt {
    struct Prompt: Encodable {
        let subtitle: String
        let busy: Bool
        let cancellable: Bool
        let local: Bool
        let branded: Bool
        let server: Int
    }

    static let signInImage: CGImage? = {
        guard let url = Bundle.main.url(forResource: "GoogleSignIn", withExtension: "png"),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }()

    var action: (() -> Void)?
    var cancel: (() -> Void)?
    var report: ((String, Bool) -> Void)?
    private(set) var prompt: Prompt?

    func show() {
        if prompt == nil { update("", busy: false, cancellable: true, local: false) }
    }

    func hide() { prompt = nil }

    func update(_ message: String, busy: Bool, cancellable: Bool, local: Bool) {
        let server = SyncServer.canChoose ? SyncServer.current : nil
        prompt = Prompt(subtitle: server.map { $0.title + " 서버" } ?? AppChannel.current.name,
                        busy: busy, cancellable: cancellable, local: local,
                        branded: Self.signInImage != nil,
                        server: server.map { $0 == .beta ? 1 : 2 } ?? 0)
        report?(message.isEmpty ? "처음 로그인하면 ‘개인’과 ‘내 회사’ 조직이 만들어집니다." : message, busy)
    }
}
