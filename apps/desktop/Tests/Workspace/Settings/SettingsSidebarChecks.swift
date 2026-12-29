import AppKit

@MainActor
func checkSettingsSidebar(in directory: URL) throws {
    let key = SidebarLayoutModel.defaultsKey
    let saved = UserDefaults.standard.object(forKey: key)
    defer { UserDefaults.standard.set(saved, forKey: key) }
    SidebarLayoutModel().save()
    checkReleaseSettings()
    let store = try WorkspaceStore(url: directory.appendingPathComponent("설정.r6workspace"), create: true)
    defer { clearNavigationHistory(store) }
    let document = try store.create(.document, name: "원고", parent: nil)
    let owner = WorkspaceWindow(store: store)
    let window = owner.window!
    defer { window.close() }
    try owner.start()
    window.setContentSize(NSSize(width: 630, height: 340))
    window.center()
    window.alphaValue = 0
    window.ignoresMouseEvents = true
    window.orderBack(nil)
    owner.showSettings(nil)
    let settings = owner.panel.settings
    let configure = NSMenuItem(title: "", action: #selector(owner.configureSync(_:)), keyEquivalent: "")
    precondition(settings.sync.isHidden && !owner.validateMenuItem(configure))
    let details = settings.subviews.compactMap { $0 as? SettingsDetailButton }
    precondition(details == [settings.editorFont, settings.sync, settings.shortcuts, settings.replacements, settings.release])
    let headers = settings.subviews.compactMap { $0 as? ExplorerHeader }.filter { !$0.isHidden }
    precondition(headers.map(\.title) == ["화면", "앱"])
    let header = headers[0]
    header.performClick(nil)
    precondition(window.firstResponder === header && settings.night.isHidden && settings.motion.isHidden)
    precondition(settings.systemScrollbars.isHidden && settings.editorFont.isHidden)
    header.performClick(nil)
    precondition(!settings.night.isHidden && !settings.motion.isHidden && !settings.editorFont.isHidden)
    precondition(!settings.systemScrollbars.isHidden)
    checkEditorFontSettings(settings)
    checkInputReplacementSettings(settings)
    precondition(settings.shortcuts.target === settings && settings.shortcuts.action != nil)
    precondition(settings.shortcuts.toolTip == DesktopCommand.keyboardShortcuts.current.toolTip)

    func openEditorFont(on side: SidebarSide = .right) {
        settings.editorFont.performClick(nil)
        precondition(settings.editorFont.expanded && settings.popover.isShown)
        let detail = settings.popover.contentViewController as! SettingsDetail
        precondition(detail.body is EditorFontSettings)
        let column = window.convertToScreen(settings.convert(settings.bounds, to: nil))
        let frame = detail.view.window!.convertToScreen(detail.view.convert(detail.view.bounds, to: nil))
        let clear = side == .right ? frame.maxX <= column.minX : frame.minX >= column.maxX
        precondition(clear, "편집기 폰트 팝오버가 설정 패널을 가립니다.")
    }

    openEditorFont()
    settings.popover.performClose(nil)
    precondition(window.firstResponder === settings.editorFont && !settings.editorFont.expanded)
    checkDetailFocusRing(settings.editorFont)
    settings.release.performClick(nil)
    precondition(settings.release.expanded && settings.popover.isShown)
    let detail = settings.popover.contentViewController as! SettingsDetail
    let development = detail.body as! ReleaseSettings
    precondition(!development.server.isEnabled && !development.subscription.isEnabled)
    precondition(!development.check.isEnabled && !development.automatic.isEnabled)
    precondition(settings.release.frame.maxY <= settings.bounds.maxY)
    settings.popover.performClose(nil)
    openEditorFont()
    checkDisplaySettings(settings, editor: owner.editor!)
    openEditorFont()
    owner.sidebarItem?.isCollapsed = true
    precondition(!settings.popover.isShown)
    owner.showSettings(nil)
    openEditorFont()
    owner.rail.explorer.performClick(nil)
    precondition(!settings.popover.isShown && owner.visiblePanel == .pins)
    precondition(owner.currentID == document.id)
    try checkSyncSettings(in: directory)
    window.setContentSize(NSSize(width: 1000, height: 690))
    window.center()
    owner.movePanel(.settings, to: .full(.left))
    owner.showSettings(nil)
    precondition(owner.isPanelVisible(.pins) && settings.superview === owner.panelHost(.settings))
    openEditorFont(on: .left)
    settings.cancelOperation(nil)
    precondition(!settings.popover.isShown && owner.isPanelVisible(.settings))
    settings.cancelOperation(nil)
    precondition(!owner.isPanelVisible(.settings) && owner.isPanelVisible(.pins))
    print("설정 체크박스·좌우 팝오버·접기와 패널 전환·동기화 제어 통과")
}

@MainActor
private func checkDetailFocusRing(_ button: SettingsDetailButton) {
    let bounds = button.bounds
    precondition(button.focusRingMaskBounds == bounds.insetBy(dx: 6, dy: 0))
    let arrow = button.subviews.compactMap { $0 as? NSImageView }.first!
    let mask = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(bounds.width), pixelsHigh: Int(bounds.height),
                                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: mask)!
    NSGraphicsContext.current!.cgContext.clear(bounds)
    NSColor.black.setFill()
    button.drawFocusRingMask()
    func alpha(_ x: CGFloat) -> CGFloat {
        mask.colorAt(x: Int(x), y: Int(bounds.midY))!.alphaComponent
    }
    precondition(alpha(2) == 0 && alpha(bounds.midX) == 1 && alpha(arrow.frame.midX) == 1)
}

@MainActor
private func checkDisplaySettings(_ settings: SettingsSidebar, editor: OutlineEditor) {
    let defaults = UserDefaults.standard
    let night = AppSettings.nightTheme
    let motion = AppSettings.editorMotion
    let systemScrollbars = AppSettings.useSystemScrollbars
    let original = NSApp.appearance
    let savedAppearance = defaults.object(forKey: "r6.appearanceMode")
    let savedNight = defaults.object(forKey: "r6.nightTheme")
    let savedMotion = defaults.object(forKey: "r6.editor.motion")
    let savedScrollbars = defaults.object(forKey: "r6.useSystemScrollbars")
    defer {
        defaults.set(savedAppearance, forKey: "r6.appearanceMode")
        AppSettings.nightTheme = night
        AppSettings.editorMotion = motion
        AppSettings.useSystemScrollbars = systemScrollbars
        NSApp.appearance = original
        defaults.set(savedNight, forKey: "r6.nightTheme")
        defaults.set(savedMotion, forKey: "r6.editor.motion")
        defaults.set(savedScrollbars, forKey: "r6.useSystemScrollbars")
    }
    let other = SettingsSidebar()
    let initial = editor.backgroundColor
    settings.night.performClick(nil)
    precondition(!settings.popover.isShown)
    precondition(defaults.bool(forKey: "r6.nightTheme") != night && AppSettings.nightTheme != night)
    precondition(other.night.state == settings.night.state && initial != editor.backgroundColor)
    precondition(editor.backgroundColor == editor.enclosingScrollView?.backgroundColor)
    settings.night.performClick(nil)
    precondition(editor.backgroundColor == initial && AppSettings.nightTheme == night)
    checkAppearanceMode(settings, other: other, editor: editor)
    for _ in 0..<2 {
        settings.motion.performClick(nil)
        let enabled = settings.motion.state == .on
        precondition(defaults.bool(forKey: "r6.editor.motion") == enabled)
        precondition(other.motion.state == settings.motion.state)
        precondition(editor.motionEnabled == (enabled && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion))
    }
    for enabled in [!systemScrollbars, systemScrollbars] {
        settings.systemScrollbars.performClick(nil)
        precondition(AppSettings.useSystemScrollbars == enabled)
        precondition(defaults.bool(forKey: "r6.useSystemScrollbars") == enabled)
        precondition(other.systemScrollbars.state == (enabled ? .on : .off))
        precondition(editor.enclosingScrollView?.scrollerStyle == (enabled ? NSScroller.preferredScrollerStyle : .overlay))
    }
    precondition(!settings.popover.isShown)
}

@MainActor
private func checkAppearanceMode(_ settings: SettingsSidebar, other: SettingsSidebar, editor: OutlineEditor) {
    let key = "r6.appearanceMode"
    let defaults = UserDefaults.standard
    AppSettings.appearanceMode = .light
    precondition(NSApp.appearance?.name == .aqua && defaults.string(forKey: key) == "light")
    settings.night.performClick(nil)
    precondition(AppSettings.appearanceMode == .dark && NSApp.appearance?.name == .darkAqua)
    precondition(defaults.string(forKey: key) == "light" && other.night.state == .on)
    let nightPaper = editor.backgroundColor
    settings.night.performClick(nil)
    precondition(AppSettings.appearanceMode == .light && NSApp.appearance?.name == .aqua)

    // Selecting plain dark mode must also remove the green writing surface.
    settings.night.performClick(nil)
    AppSettings.appearanceMode = .dark
    precondition(NSApp.appearance?.name == .darkAqua && defaults.string(forKey: key) == "dark")
    precondition(!AppSettings.nightTheme && settings.night.state == .off && other.night.state == .off)
    precondition(editor.backgroundColor != nightPaper && editor.enclosingScrollView?.backgroundColor == editor.backgroundColor)

    AppSettings.appearanceMode = .system
    precondition(NSApp.appearance == nil && defaults.object(forKey: key) == nil)
    precondition(AppSettings.appearanceMode == .system)
}

@MainActor
private func checkSyncSettings(in directory: URL) throws {
    let store = try WorkspaceStore(url: directory.appendingPathComponent("동기화.r6workspace"), create: true)
    let endpoint = try SyncEndpoint(server: AppChannel.dev.server, workspace: store.id, token: "fixture")
    try store.enableSync(server: endpoint.binding.server, workspace: store.id, publish: true)
    let key = SyncLocation(store: store, binding: endpoint.binding).pauseKey
    UserDefaults.standard.set(true, forKey: key)
    defer {
        UserDefaults.standard.removeObject(forKey: key)
        clearNavigationHistory(store)
    }
    let owner = WorkspaceWindow(store: store)
    let window = owner.window!
    defer { window.close() }
    try owner.start()
    window.alphaValue = 0
    window.ignoresMouseEvents = true
    window.orderBack(nil)
    owner.syncUI.button.performClick(nil)
    let settings = owner.panel.settings
    precondition(owner.visiblePanel == .settings && settings.sync.expanded)
    let headers = settings.subviews.compactMap { $0 as? ExplorerHeader }.filter { !$0.isHidden }
    precondition(headers.map(\.title) == ["화면", "워크스페이스", "앱"])
    precondition(settings.release.frame.maxY <= settings.bounds.maxY)
    let detail = settings.popover.contentViewController as! SettingsDetail
    let body = detail.body as! SyncSettings
    precondition(!body.toggle.isEnabled && !body.download.isEnabled)
    try owner.syncUI.authorize(endpoint)
    precondition(body.toggle.isEnabled && body.download.isEnabled && body.toggle.title == "동기화 재개")
    // Pause again before yielding the main actor to the worker.
    precondition(body.toggle.sendAction(body.toggle.action, to: body.toggle.target))
    precondition(!owner.syncUI.paused && body.toggle.title == "동기화 일시 정지")
    owner.toggleSync(nil)
    precondition(owner.syncUI.paused && body.toggle.title == "동기화 재개")
    settings.editorFont.performClick(nil)
    precondition(!settings.sync.expanded && settings.editorFont.expanded)
    owner.configureSync(nil)
    precondition(settings.sync.expanded && !settings.editorFont.expanded)
    let workspace = headers[1]
    workspace.performClick(nil)
    precondition(!workspace.isHidden && settings.sync.isHidden && !settings.popover.isShown)
    owner.configureSync(nil)
    precondition(workspace.expanded && !settings.sync.isHidden && settings.sync.expanded)
    owner.syncUI.stop()
    precondition(!((settings.popover.contentViewController as! SettingsDetail).body as! SyncSettings).toggle.isEnabled)
}
