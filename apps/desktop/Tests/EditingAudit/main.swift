import AppKit

// Use an isolated editor, never the user's documents or input source.
final class AuditWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
}

// A forced snapshot repaints stale controls and hides the bug. Observe normal draws instead.
final class AuditEditor: OutlineEditor {
    private let board = NSPasteboard.withUniqueName()
    override var editingPasteboard: NSPasteboard { board }

    // AppKit can move a cached fragment after a reflow without repainting it.
    private struct Paint {
        weak var fragment: OutlineFragment?
        let localFirst: CGRect
        let controls: RowLayout.Controls
    }
    private var paints: [UInt64: Paint] = [:]

    func paintedHandle(for row: RowLayout) -> CGRect? {
        guard let paint = paints[row.id], paint.controls == row.controls,
              let fragment = paint.fragment, row.fragment == nil || row.fragment === fragment else { return nil }
        let origin = fragment.layoutFragmentFrame.origin
        let inset = textContainerOrigin
        let first = paint.localFirst.offsetBy(dx: origin.x + inset.x, dy: origin.y + inset.y)
        return RowLayout.handle(for: first.offsetBy(dx: -paint.controls.markerWidth, dy: 0))
    }

    override func drawControls(for rows: [RowLayout], at point: CGPoint) {
        super.drawControls(for: rows, at: point)
        guard let fragment = rows.first?.fragment else { return }
        for row in rows {
            // Reapply the fragment origin before computing the midpoint, in the same order as RowLayout.
            let first = row.first.offsetBy(dx: -row.origin.x, dy: -row.origin.y)
            paints[row.id] = Paint(fragment: fragment, localFirst: first, controls: row.controls)
        }
    }
}

let app = NSApplication.shared
try registerEditorTestFonts()
// A previous interrupted font-size test can leave this executable's defaults changed.
AppSettings.editorFont = EditorFont()
app.setActivationPolicy(.prohibited)
let frame = NSRect(x: 0, y: 0, width: 760, height: 640)
let window = AuditWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
let view = AuditEditor(frame: frame)
view.allowsMotion = !CommandLine.arguments.contains("--no-motion")
let scroll = NSScrollView(frame: frame)
window.alphaValue = 0
window.ignoresMouseEvents = true
scroll.hasVerticalScroller = true
scroll.autohidesScrollers = true
scroll.documentView = view
window.contentView = scroll
window.makeFirstResponder(view)
window.orderBack(nil)
defer {
    view.editingPasteboard.releaseGlobally()
    window.orderOut(nil)
}

let here = NSRange(location: NSNotFound, length: 0)
@MainActor func type(_ text: String, replacing range: NSRange = here) {
    view.insertText(text, replacementRange: range)
}
@MainActor func select(_ start: Int, _ length: Int = 0) {
    view.setSelectedRange(NSRange(location: start, length: length))
}
@MainActor func mark(_ text: String) {
    view.setMarkedText(text, selectedRange: NSRange(location: text.utf16.count, length: 0), replacementRange: here)
}
@MainActor func settle(_ seconds: Double = 0.25) {
    window.displayIfNeeded()
    CATransaction.flush()
    RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds))
    window.displayIfNeeded()
}
@MainActor func caret() -> NSRect {
    view.subviews.first { $0 is NSTextInsertionIndicator && !$0.isHidden }?.frame ?? .zero
}
@MainActor func anchor() -> NSRect {
    let screen = view.firstRect(forCharacterRange: view.selectedRange(), actualRange: nil)
    return view.convert(window.convertFromScreen(screen), from: nil)
}
@MainActor func load(_ text: String = "") throws {
    try view.load(Outline().data())
    if !text.isEmpty {
        type(text)
        try view.load(view.fileData())
    }
    window.displayIfNeeded()
}
@MainActor func loadRows(_ input: [(parent: Int, text: String)]) throws {
    let rows = input.enumerated().map { i, row in
        ["id": i + 1, "parent": row.parent, "text": row.text] as [String: Any]
    }
    try view.load(JSONSerialization.data(withJSONObject: ["version": 1, "rows": rows]))
}
@MainActor func document(_ label: String, expected: String? = nil) throws {
    let stored = try Outline(data: view.fileData()).rows.map(\.text).joined(separator: "\n")
    print(label, "view", view.string.debugDescription, "stored", stored.debugDescription,
          "selection", view.selectedRange(), "marked", view.hasMarkedText())
    precondition(!view.hasMarkedText() && view.string.utf8.elementsEqual(stored.utf8), label)
    if let expected { precondition(stored.utf8.elementsEqual(expected.utf8), label) }
}

func usage() -> Never {
    print("usage: apps/desktop/Tests/EditingAudit/run.sh [--no-motion] [--viewport [SEED ...] | --composition [SEED ...] | --stress [SEED ...] | --trial SEED NUMBER | --edges [SEED ...] | --probes [SEED ...] | --ranges [SEED ...] | --blocks | --crash]")
    exit(2)
}

let arguments = CommandLine.arguments.dropFirst().filter { $0 != "--no-motion" }
switch arguments.first {
case nil:
    // The wrap points below require a non-overlay scroller. Exercise its first appearance
    // before any other document can prime TextKit's viewport.
    scroll.scrollerStyle = .legacy
    try caretAfterViewportChanges()
    try levels()
    try input()
    try paintedRows()
    try adjacentBlanks()
    try unchangedBlankSuffix()
    try deleteNearDocumentEnd()
    try indentBlanks()
    try viewport()
    try trailingCaretAfterReopen()
    try wrappedCaret()
    try caretAfterReflow()
    try multilineHandles()
    try formattedInput()
    try codeBlockInput()
    try commentAfterTrailingDelete()
    try scaledRowHeights()
case "--blocks" where arguments.count == 1:
    try checkBlockRanges()
    try checkNestedInput()
    try checkSecondarySelections()
    try checkParagraphPastes()
case "--crash" where arguments.count == 1:
    try replaceEarlierRow()
case "--viewport", "--composition", "--stress", "--edges", "--probes", "--ranges":
    let seeds = arguments.dropFirst().compactMap { UInt64($0) }
    guard seeds.count == arguments.count - 1 else { usage() }
    var failures = 0
    if arguments.first == "--viewport" {
        let original: [UInt64] = [42424, 77771, 318, 16, 20002, 261225, 909, 808, 707, 100000007]
        for seed in seeds.isEmpty ? original : seeds { failures += try viewportStress(seed: seed) }
    } else if arguments.first == "--composition" {
        try selectedMarkBeforeReplacement()
        try selectedMarkAfterReplacement()
        try movePastMarkedBreak()
        let original: [UInt64] = [1408, 661, 345067, 770077, 247, 8128, 65537, 15, 29, 20261225]
        for seed in seeds.isEmpty ? original : seeds { failures += try compositionStress(seed: seed) }
    } else if arguments.first == "--probes" {
        for seed in seeds.isEmpty ? [nil] : seeds.map(Optional.some) {
            print("probes", seed.map(String.init) ?? "minimal", "motion", view.motionEnabled)
            failures += try windowProbes(seed: seed)
            failures += try inputProbes(seed: seed)
            failures += try treeProbes(seed: seed)
            failures += try multiProbes(seed: seed)
        }
        print("probes failed", failures)
    } else if arguments.first == "--ranges" {
        for seed in seeds.isEmpty ? [92000] : seeds { failures += try rangeStress(seed: seed, board: view.editingPasteboard) }
    } else if arguments.first == "--stress" {
        for seed in seeds.isEmpty ? [103] : seeds { failures += try stress(seed: seed) }
    } else if seeds.isEmpty {
        failures = try edges()
    } else {
        for seed in seeds { failures += try edges(seed: seed) }
    }
    if failures > 0 { exit(1) }
case "--trial" where arguments.count == 3:
    guard let seed = UInt64(arguments[1]), let trial = Int(arguments[2]), (1...200).contains(trial) else { usage() }
    if try stress(seed: seed, trial: trial) > 0 { exit(1) }
default:
    usage()
}
