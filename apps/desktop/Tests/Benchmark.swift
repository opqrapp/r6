import AppKit

// Measure synchronous AppKit calls, excluding the keyboard, input source and display.
@MainActor
func benchmark() throws {
    let body = String(repeating: "다음 회의 준비", count: 5)
    precondition(body.utf16.count == 40)
    let rows = (1...10_000).map { id in
        let parent = (3...102).contains(id) ? 2 : (104...111).contains(id) ? id - 1 : 0
        return #"{"id":\#(id),"parent":\#(parent),"text":"\#(body)"}"#
    }
    let data = Data(#"{"version":1,"rows":[\#(rows.joined(separator: ","))]}"#.utf8)
    let scroll = NSScrollView(frame: window.contentView!.bounds)
    window.contentView = scroll
    scroll.documentView = editor
    window.makeFirstResponder(editor)
    try editor.load(data)
    editor.setSelectedRange(NSRange(location: 41, length: 0))

    func elapsed(_ action: () -> Void) -> Double {
        let start = CACurrentMediaTime()
        action()
        return (CACurrentMediaTime() - start) * 1000
    }
    func report(_ name: String, _ times: [Double]) {
        let p95 = times.sorted()[times.count * 95 / 100 - 1]
        print(String(format: "%@ %d회 p95 %.2f ms", name, times.count, p95))
    }
    print("1만 행 · 행당 40자 · 화면 표시 전 메인 스레드 처리 시간")
    var inserts: [Double] = [], marks: [Double] = [], moves: [Double] = []
    for _ in 0..<1_000 {
        autoreleasepool {
            inserts.append(elapsed { type("가") })
            editor.deleteBackward(nil)
            mark("ㄱ")
            marks.append(elapsed { mark("가") })
            type("가")
            editor.deleteBackward(nil)
        }
    }
    report("한 글자 삽입", inserts)
    report("조합 갱신", marks)
    // Include viewport drawing and row animation setup in the move measurement.
    window.alphaValue = 0
    window.ignoresMouseEvents = true
    window.orderBack(nil)
    defer { window.orderOut(nil) }
    window.displayIfNeeded()
    editor.toggleOutlineMode(nil)
    for i in 0..<100 {
        autoreleasepool {
            let up = i.isMultiple(of: 2)
            moves.append(elapsed { up ? editor.moveRowUp(nil) : editor.moveRowDown(nil) })
            precondition(editor.selectedRange().location == (up ? 0 : 41))
            CATransaction.flush()
        }
    }
    editor.toggleOutlineMode(nil)
    report("자식 100개가 있는 가지 이동", moves)
    editor.setSelectedRange(NSRange(location: 40, length: 0))
    var returns: [Double] = [], deletions: [Double] = []
    for _ in 0..<100 {
        autoreleasepool {
            returns.append(elapsed { editor.insertNewline(nil) })
            precondition(editor.selectedRange().location == 41)
            CATransaction.flush()
            deletions.append(elapsed { editor.deleteBackward(nil) })
            precondition(editor.selectedRange().location == 40)
            CATransaction.flush()
        }
    }
    report("Return으로 행 추가", returns)
    report("Backspace로 행 삭제", deletions)
    try editor.verifySaved(data)
    try benchmarkWorkspace()
    try benchmarkStructuralSaves()
    try benchmarkHistory()
}
