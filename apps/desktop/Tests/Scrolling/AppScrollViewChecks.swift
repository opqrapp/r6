import AppKit

@MainActor
func checkAppScrollView() {
    let saved = UserDefaults.standard.object(forKey: "r6.useSystemScrollbars")
    let original = AppSettings.useSystemScrollbars
    defer {
        AppSettings.useSystemScrollbars = original
        UserDefaults.standard.set(saved, forKey: "r6.useSystemScrollbars")
    }
    AppSettings.useSystemScrollbars = false
    let frame = NSRect(x: 0, y: 0, width: 300, height: 200)
    let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
    let scroll = AppScrollView(frame: frame)
    scroll.hasHorizontalScroller = true
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    let document = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 800))
    scroll.documentView = document
    window.contentView = scroll
    scroll.layoutSubtreeIfNeeded()
    let size = scroll.contentSize
    precondition(scroll.scrollerStyle == .overlay && size == frame.size)
    precondition(scroll.verticalScroller is AppScroller && scroll.horizontalScroller is AppScroller)
    if NSScrollView.isCompatibleWithResponsiveScrolling {
        precondition(AppScrollView.isCompatibleWithResponsiveScrolling)
    }

    func thumbs() -> [ScrollThumb] { scroll.subviews.compactMap { $0 as? ScrollThumb } }
    func notify(_ view: NSScrollView) {
        NotificationCenter.default.post(name: NSScrollView.didLiveScrollNotification, object: view)
    }
    func move(to point: NSPoint) {
        scroll.contentView.scroll(to: point)
        scroll.reflectScrolledClipView(scroll.contentView)
    }
    move(to: NSPoint(x: 40, y: 60))
    notify(NSScrollView())
    precondition(thumbs().isEmpty, "다른 패널 또는 자동 이동에 반응함")
    move(to: NSPoint(x: 40, y: 90))
    notify(scroll)
    precondition(thumbs().count == 1 && thumbs()[0].frame.height > thumbs()[0].frame.width)
    move(to: NSPoint(x: 90, y: 90))
    notify(scroll)
    precondition(thumbs().count == 2 && thumbs().contains { $0.frame.width > $0.frame.height })
    precondition(scroll.contentSize == size, "막대가 표시되며 본문 폭이 변경됨")

    AppSettings.useSystemScrollbars = true
    precondition(scroll.scrollerStyle == NSScroller.preferredScrollerStyle && thumbs().isEmpty)
    AppSettings.useSystemScrollbars = false
    precondition(scroll.scrollerStyle == .overlay)
    move(to: NSPoint(x: 100, y: 120))
    notify(scroll)
    precondition(thumbs().count == 2)
    scroll.hasVerticalScroller = false
    precondition(thumbs().count == 1)
    window.contentView = nil
    precondition(thumbs().isEmpty)
}
