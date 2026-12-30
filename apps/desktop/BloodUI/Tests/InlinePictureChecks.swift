#if R6_BLOOD_TESTS
import Foundation
import ImageIO
import UniformTypeIdentifiers

extension ServiceChecks {
    func checkPictures(in store: WorkspaceStore) throws {
        let url = store.url.deletingLastPathComponent().appendingPathComponent("화면.png")
        let folder = try find("미디어", in: call(5, text: "미디어")).id
        let target = try find("그림 자료", in: call(4, parent: folder, text: "그림 자료")).id
        try call(2, target)
        guard let context = CGContext(data: nil, width: 1200, height: 600, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let image = context.makeImage(),
              let output = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw WorkspaceStoreError.missingAsset }
        CGImageDestinationAddImage(output, image, nil)
        try check(CGImageDestinationFinalize(output))
        let input = try JSONSerialization.data(withJSONObject: ["start": 0, "len": 0, "value": url.path])
        try call(32, target, parent: 1, text: String(decoding: input, as: UTF8.self))
        let data = try call(31, target)
        try check(!String(decoding: data, as: UTF8.self).contains(store.url.path))
        struct Metadata: Decodable {
            struct Image: Decodable { let document, key, width, height: UInt64 }
            let image: Image
        }
        let entries = try JSONDecoder().decode([Metadata].self, from: data)
        guard let photo = entries.first?.image else { throw WorkspaceStoreError.missingAsset }
        try check(photo.document == target && photo.width == 1_200 && photo.height == 600)
        guard let handle = desktopThumbnail(target, photo.key) else { throw WorkspaceStoreError.missingAsset }
        let preview = Unmanaged<CGImage>.fromOpaque(handle).takeRetainedValue()
        try check(preview.width == 960 && preview.height == 480)
        try check(desktopThumbnail(target, 0) == nil)
        try checkFindPicture(in: store, document: target, original: photo.key)
        try checkAttachmentDisplay(in: store, document: target)
        try call(3, target, text: #"{"version":1,"rows":[{"id":1,"parent":0,"text":"지운 그림"}]}"#)
        try call(31, target)
        try check(desktopThumbnail(target, photo.key) == nil)
        try checkAudio(in: store, folder: folder)
    }

    private struct Display: Decodable {
        let scalar, session: UInt64
        let name, caption: String
        let preferred: Int
        let audio: Bool
    }

    private func displays(_ document: UInt64) throws -> [Display] {
        try JSONDecoder().decode([Display].self, from: call(31, document))
    }

    @discardableResult
    private func displayEdit(_ op: Int, value: String, token: Display, document: UInt64,
                             start: Int, success: Bool = true) throws -> String {
        let params: [String: Any] = ["op": op, "value": value, "scalar": token.scalar,
                                     "session": token.session, "start": start]
        let data = try JSONSerialization.data(withJSONObject: params)
        let result = try call(36, document, parent: 1, text: String(decoding: data, as: UTF8.self), success: success)
        return String(decoding: result, as: UTF8.self)
    }

    private func checkAttachmentDisplay(in store: WorkspaceStore, document: UInt64) throws {
        let uuid = try service.entry(document).id
        let original = try Outline(data: call(2, document)).rows[0].text
        let repeated = #"{"version":1,"rows":[{"id":1,"parent":0,"text":"🌱\#(original)\#(original)"}]}"#
        try call(3, document, text: repeated)
        guard let token = try displays(document).first else { throw WorkspaceStoreError.missingAsset }
        try check(!token.audio && token.preferred == 0 && token.session > 0)
        try displayEdit(295, value: "481", token: token, document: document, start: 3, success: false)
        try displayEdit(295, value: "47", token: token, document: document, start: 3, success: false)
        try displayEdit(295, value: "140", token: token, document: document, start: 1, success: false)
        let next = try displayEdit(295, value: "140", token: token, document: document, start: 3)
        try check(next != original && next.utf16.count == 1)
        try check(Outline(data: call(2, document)).rows[0].text == "🌱" + original + next)
        try displayEdit(296, value: "다른 위치", token: token, document: document, start: 3, success: false)
        guard let resized = try displays(document).last else { throw WorkspaceStoreError.missingAsset }
        try check(resized.preferred == 140 && resized.scalar != token.scalar)
        try displayEdit(296, value: "발표 자료", token: resized, document: document, start: 3)
        guard let caption = try displays(document).last else { throw WorkspaceStoreError.missingAsset }
        try check(caption.caption == "발표 자료")
        try displayEdit(297, value: " ", token: caption, document: document, start: 3, success: false)
        try displayEdit(297, value: "화면 예시", token: caption, document: document, start: 3)
        let parts = try store.load(uuid).rows[0].content.filter { $0.type == .image }
        try check(parts.count == 2 && parts[0].assetID == parts[1].assetID)
        try check(parts[0].width == nil && parts[0].caption == nil && parts[0].name == "화면.png")
        try check(parts[1].width == 140 && parts[1].caption == "발표 자료" && parts[1].name == "화면 예시")
        guard let renamed = try displays(document).last else { throw WorkspaceStoreError.missingAsset }
        let combined = #"{"name":"  새 이름  ","width":"165","caption":"  한국어 👋"}"#
        try displayEdit(620, value: combined.replacingOccurrences(of: "165", with: "481"), token: renamed,
                        document: document, start: 3, success: false)
        try check(store.load(uuid).rows[0].content.filter { $0.type == .image } == parts)
        try displayEdit(620, value: combined, token: renamed, document: document, start: 3)
        guard let changed = try displays(document).last else { throw WorkspaceStoreError.missingAsset }
        try check(changed.name == "새 이름" && changed.preferred == 165 && changed.caption == "  한국어 👋")
        try displayEdit(295, value: "", token: changed, document: document, start: 3)
        try check(displays(document).last?.preferred == 0)
        // Restoring the old Blood history snapshot must recover the old typed parts.
        try call(3, document, text: repeated)
        try check(displays(document).count == 1 && displays(document).first?.caption.isEmpty == true)
        try call(17, document)
        try check(displays(document).first?.session != token.session)
        try displayEdit(296, value: "이전 문서", token: token, document: document, start: 3, success: false)
    }

    private func checkAudio(in store: WorkspaceStore, folder: UInt64) throws {
        let url = store.url.deletingLastPathComponent().appendingPathComponent("발표.wav")
        let document = try find("소리 자료", in: call(4, parent: folder, text: "소리 자료")).id
        try call(2, document)
        // One 8-bit mono silent frame and padding.
        let wav = Data([82,73,70,70,38,0,0,0,87,65,86,69,102,109,116,32,16,0,0,0,1,0,1,0,
                        64,31,0,0,64,31,0,0,1,0,8,0,100,97,116,97,1,0,0,0,128,0])
        try wav.write(to: url)
        let input = try JSONSerialization.data(withJSONObject: ["start": 0, "len": 0, "value": url.path])
        try call(32, document, parent: 1, text: String(decoding: input, as: UTF8.self))
        guard let token = try displays(document).first else { throw WorkspaceStoreError.missingAsset }
        try check(token.audio && token.name == "발표.wav")
        try displayEdit(296, value: "회의 녹음", token: token, document: document, start: 0)
        guard let updated = try displays(document).first else { throw WorkspaceStoreError.missingAsset }
        try check(updated.audio && updated.caption == "회의 녹음")
        let preview = try call(35, document, parent: updated.scalar)
        let source = URL(fileURLWithPath: String(decoding: preview, as: UTF8.self))
        defer { service.releasePreview(source) }
        try check(Data(contentsOf: source) == wav)
        let parent = url.deletingLastPathComponent()
        let copy = parent.appending(component: "사본.wav")
        try service.exportPreview(source, to: copy)
        try check(Data(contentsOf: copy) == wav)
        let marker = Data("교체 전".utf8)
        try marker.write(to: copy)
        try marker.write(to: source)
        try service.exportPreview(source, to: copy)
        try check(Data(contentsOf: copy) == wav)
        let protected = parent.appending(component: "원본.r6")
        try marker.write(to: protected)
        try check((try? store.saveAttachmentCopy(source, to: store.url.appending(component: "추가.txt"))) == nil)
        try check((try? store.saveAttachmentCopy(parent.appending(component: "없는 원본"), to: copy)) == nil)
        try check(Data(contentsOf: copy) == wav)
        try displayEdit(296, value: "바뀐 내용", token: updated, document: document, start: 0)
        try check((try? service.exportPreview(source, to: protected)) == nil)
        try check(Data(contentsOf: protected) == marker)
        try call(35, document, parent: token.scalar, success: false)
    }
}
#endif
