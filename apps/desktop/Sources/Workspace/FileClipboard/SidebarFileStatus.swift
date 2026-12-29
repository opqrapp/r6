import AppKit

/// Keep the operation visible even if the source folder has been collapsed.
final class SidebarFileStatus: NSTextField {
    private var pending = ""
    private var dismissal: Task<Void, Never>?

    init() {
        super.init(frame: .zero)
        isEditable = false
        isSelectable = false
        isBordered = false
        drawsBackground = false
        maximumNumberOfLines = 1
        lineBreakMode = .byTruncatingMiddle
        font = .r6Font(ofSize: 12)
        textColor = .padoSecondary
        isHidden = true
    }

    required init?(coder: NSCoder) { nil }

    func update(_ transfer: WorkspaceFileTransfer?) {
        dismissal?.cancel()
        pending = transfer.map { $0.source.name + ($0.move ? " · 이동 대기" : " · 복사됨") } ?? ""
        display(pending)
    }

    func notice(_ message: String) {
        dismissal?.cancel()
        display(message)
        dismissal = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            guard let self else { return }
            display(pending)
        }
    }

    private func display(_ message: String) {
        stringValue = message
        toolTip = message.isEmpty ? nil : message
        isHidden = message.isEmpty
        superview?.needsLayout = true
    }
}

extension WorkspaceSidebar {
    func displayFileClipboard(_ transfer: WorkspaceFileTransfer?) {
        showCutFile(transfer?.move == true ? transfer?.source.id : nil)
        fileStatus.update(transfer)
    }
}
