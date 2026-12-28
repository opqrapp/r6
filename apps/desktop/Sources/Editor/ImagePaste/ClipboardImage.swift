import AppKit
import UniformTypeIdentifiers

@MainActor
enum ClipboardImage {
    private static let formats: [UTType] = [.png, .jpeg, .tiff]
    private static let types = formats.map { NSPasteboard.PasteboardType($0.identifier) }

    static func advertised(on board: NSPasteboard) -> Bool {
        board.availableType(from: types) != nil
    }

    static func format(on board: NSPasteboard) -> UTType? {
        // Reading a type directly from the board would silently take the first of many images.
        guard let items = board.pasteboardItems, items.count == 1, let item = items.first,
              !item.types.contains(.fileURL) else { return nil }
        return formats.first { item.types.contains(NSPasteboard.PasteboardType($0.identifier)) }
    }

    static func prefersImage(on board: NSPasteboard) -> Bool {
        guard advertised(on: board) else { return false }
        // An empty text fallback must not delete a selection. Whitespace is still text.
        return board.availableType(from: [.string]) == nil || board.string(forType: .string)?.isEmpty == true
    }
}

extension OutlineEditor {
    func validateImagePaste(_ action: Selector?) -> Bool? {
        let explicit = action == #selector(pasteImage(_:))
        guard explicit || action == #selector(paste(_:)) else { return nil }
        let board = editingPasteboard
        guard ClipboardImage.advertised(on: board) else { return explicit ? false : nil }
        if !explicit, board.availableType(from: [.string]) != nil { return isEditable }
        return canPasteImage && ClipboardImage.format(on: board) != nil
    }

    @objc func pasteImage(_ sender: Any?) {
        finishComposition()
        endTypingGroup()
        readClipboardImage(from: editingPasteboard)
    }

    func readClipboardImage(from board: NSPasteboard) {
        guard !isPreparingImagePaste else { return }
        guard canPasteImage else {
            warn("편집 가능한 워크스페이스 문서에서 삽입 위치 한 곳을 선택해 주세요.")
            return
        }
        let change = board.changeCount
        guard let type = ClipboardImage.format(on: board) else {
            warn("PNG, JPEG 또는 TIFF 이미지 한 장만 복사해 주세요.")
            return
        }
        guard let data = board.data(forType: .init(type.identifier)), !data.isEmpty, board.changeCount == change else {
            warn("이미지를 읽을 수 없습니다. 다시 복사해 주세요.")
            return
        }
        startImagePaste(data, type: type)
    }
}
