import AppKit

extension OutlineEditor {
    var selectedImageIndex: Int? {
        let range = selectedRange()
        guard range.length == 1, !isOutlineMode, selectedRanges.count == 1, canFollow,
              let storage = textStorage, workspace?.part(in: storage, at: range.location)?.type == .image else { return nil }
        return range.location
    }
}
