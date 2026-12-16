import AppKit
import Carbon
import ScreenCaptureKit

func quartzPoint(_ p: CGPoint, screen: NSScreen) -> CGPoint {
    CGPoint(x:screen.frame.minX+p.x, y:NSScreen.screens[0].frame.maxY-screen.frame.maxY+p.y)
}

@MainActor final class Controller: NSObject, NSApplicationDelegate {
    let icons = IconSettings()
    var item: NSStatusItem?
    var statusMenu: StatusMenu?
    var settingsWindow: NSWindow?
    let panel = Overlay(contentRect:.zero,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
    let canvas = Canvas()
    var target: NSScreen?
    var scrolling: ScrollSession?
    var lastScroll: ContinuousClock.Instant?
    private var scrollHotKeyDown: UInt32?
    let shortcuts = Shortcuts()
    var shortcut: String { shortcuts.label(.grid) }
    var hintShortcut: String { shortcuts.label(.hints) }
    let cache = HintCache()
    var preload: Task<Void,Never>?
    var scan: Task<Void,Never>?
    var hintScope: HintScope?
    private var linkScan: Task<Void,Never>?
    private var textLinks: TextLinks?
    private var selectingLink = false
    private var switchedAt: ContinuousClock.Instant?
    var webStartup: (pid: pid_t, start: ContinuousClock.Instant)?
    var capture: Task<Void,Never>?
    var checkedPoint: CGPoint?
    let checking = CommandLine.arguments.contains("--check")

    func applicationDidFinishLaunching(_ notification: Notification) {
        panel.animationBehavior = .none
        panel.onHide = { [weak self] in self?.clearSelection() }
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .screenSaver
        panel.collectionBehavior = [.moveToActiveSpace,.fullScreenAuxiliary,.stationary]
        panel.hidesOnDeactivate = false
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.contentView = canvas
        panel.openSettings = { [weak self] in self?.showSettings() }
        panel.handle = { [weak self] in self?.key($0) }
        panel.releaseKey = { [weak self] code in
            guard let session = self?.scrolling, session.motion.held == code else { return }
            if session.motion.cruising { session.stop() }
            else { session.motion.release(code) }
        }
        if checking { check(); return }
        if CommandLine.arguments.contains("--permissions") {
            print("Accessibility=\(AXIsProcessTrusted()) PostEvent=\(CGPreflightPostEventAccess()) ScreenCapture=\(CGPreflightScreenCaptureAccess())")
            NSApp.terminate(nil)
            return
        }
        NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(applicationSwitched(_:)),
            name:NSWorkspace.didActivateApplicationNotification,object:nil)
        NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(applicationSwitched(_:)),
            name:NSWorkspace.activeSpaceDidChangeNotification,object:nil)
        NSEvent.addGlobalMonitorForEvents(matching:[.flagsChanged,.scrollWheel,.magnify,.smartMagnify,.leftMouseDown,.rightMouseDown,.otherMouseDown]) { [weak self] event in
            guard let self else { return }
            if event.type == .scrollWheel,
               event.cgEvent?.getIntegerValueField(.eventSourceUserData) == ScrollSession.marker { return }
            if event.type == .flagsChanged {
                if self.shortcuts.shouldPreload(event.modifierFlags) {
                    self.prepareHints()
                }
            } else {
                if self.statusMenu?.isVisible == true && [.leftMouseDown,.rightMouseDown,.otherMouseDown].contains(event.type) {
                    self.statusMenu?.orderOut(nil)
                }
                self.invalidateScreen()
                if event.type == .smartMagnify || event.type == .magnify,
                   let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
                   let point = CGEvent(source:nil)?.location {
                    self.cache.magnified(at:point,pid:pid)
                }
            }
        }
        var specs = [kEventHotKeyPressed,kEventHotKeyReleased].map {
            EventTypeSpec(eventClass:OSType(kEventClassKeyboard),eventKind:UInt32($0))
        }
        let status = InstallEventHandler(GetApplicationEventTarget(), { _,event,context in
            var hotKeyID = EventHotKeyID()
            guard let context, let event,
                  GetEventParameter(event,EventParamName(kEventParamDirectObject),EventParamType(typeEventHotKeyID),
                                    nil,MemoryLayout<EventHotKeyID>.size,nil,&hotKeyID) == noErr,
                  hotKeyID.signature == Shortcut.signature else { return OSStatus(eventNotHandledErr) }
            let controller = Unmanaged<Controller>.fromOpaque(context).takeUnretainedValue()
            if GetEventKind(event) == kEventHotKeyReleased {
                if controller.scrollHotKeyDown == hotKeyID.id { controller.scrollHotKeyDown = nil }
            } else {
                controller.handleShortcut(hotKeyID.id)
            }
            return noErr
        },2,&specs,Unmanaged.passUnretained(self).toOpaque(),nil)
        if status == noErr { shortcuts.start() }
        else { shortcuts.start(register:{ _ in nil }) }
        configureMenus()
        print("yodaka \(shortcut)  \(hintShortcut)  \(shortcuts.label(.scroll))")
        fflush(stdout)
    }
    func handleShortcut(_ id: UInt32) {
        guard let action = shortcuts.action(for:id) else { return }
        // Carbon delivers our own registered combinations before the local key monitor.
        if shortcuts.recording != nil && settingsWindow?.isKeyWindow == true {
            if let key = shortcuts[action] { shortcuts.receive(key) }
        } else if action == .scroll {
            guard scrollHotKeyDown != id else { return }
            scrollHotKeyDown = id
            toggleScroll()
        } else {
            toggleMode(hints:action == .hints)
        }
    }
    @objc func permission() {
        if !CGPreflightPostEventAccess() { _ = CGRequestPostEventAccess() }
        NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
    @objc func applicationSwitched(_ notification: Notification) {
        switchedAt = .now
        statusMenu?.orderOut(nil)
        invalidateScreen()
    }
    func invalidateScreen() {
        invalidateHints()
        if scrolling != nil { panel.orderOut(nil); return }
        guard panel.isVisible, canvas.loading || textLinks != nil || linkScan != nil else { return }
        if canvas.hintMode {
            panel.orderOut(nil)
        } else {
            scan?.cancel()
            canvas.loading = false
            canvas.hints = []
        }
    }
    func invalidateHints() {
        preload?.cancel()
        cache.invalidate()
    }
    func prepareHints() {
        if let lastScroll, ContinuousClock.now - lastScroll < .milliseconds(180) { return }
        guard !panel.isVisible, AXIsProcessTrusted(), let screen = NSScreen.main,
              let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier, pid != getpid() else { return }
        let frame = CGRect(origin:quartzPoint(.zero,screen:screen),size:screen.frame.size)
        preload?.cancel()
        preload = Task { @MainActor in
            guard let scope = await HintScope.current(pid:pid,screen:frame),
                  !Task.isCancelled, !panel.isVisible else { return }
            _ = cache.load(scope,preload:true)
        }
    }
    func applicationDidChangeScreenParameters(_ notification: Notification) {
        invalidateHints()
        panel.orderOut(nil)
    }
    @objc func toggle() { toggleMode(hints:false) }
    @objc func toggleHints() { toggleMode(hints:true) }
    func toggleMode(hints: Bool) {
        statusMenu?.orderOut(nil)
        if panel.isVisible && scrolling == nil && canvas.hintMode == hints { panel.orderOut(nil); return }
        if let screen = panel.isVisible ? target : NSScreen.main { show(screen,hints:hints) }
    }
    private func clearLinks() {
        linkScan?.cancel()
        linkScan = nil
        if textLinks != nil { canvas.hints.removeAll { $0.textLink != nil } }
        textLinks = nil
        selectingLink = false
    }
    func clearSelection() {
        scrolling?.stop()
        scrolling = nil
        canvas.scroll = nil
        clearLinks()
        scan?.cancel()
        scan = nil
        hintScope = nil
        canvas.loading = false
        canvas.hints = []
        canvas.hintMode = false
        resetHintInput()
        resetZoom()
    }
    func show(_ screen: NSScreen, hints: Bool = false) {
        clearSelection()
        target = screen
        panel.setFrame(screen.frame,display:false,animate:false)
        canvas.grid = Grid(bounds:CGRect(origin:.zero,size:screen.frame.size))
        canvas.hintMode = hints
        let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier
        panel.makeKeyAndOrderFront(nil)
        let local = pid == getpid() && settingsWindow?.isMainWindow == true
        guard !checking || local else { return }
        guard let pid, pid != getpid() || local else {
            if hints { fallback("클릭할 창을 먼저 선택하세요") }
            return
        }
        if local {
            // Our own window doesn't have a cache observer for moves or resizes.
            cache.invalidate()
        } else if !AXIsProcessTrusted() {
            if hints { fallback("손쉬운 사용 권한을 허용하세요") }
            return
        }
        let frame = CGRect(origin:quartzPoint(.zero,screen:screen),size:screen.frame.size)
        canvas.loading = true
        scan = Task { @MainActor [self] in
            // A browser can settle on a snap point after the final wheel event.
            if let lastScroll, ContinuousClock.now < lastScroll + .milliseconds(180) {
                try? await ContinuousClock().sleep(until:lastScroll + .milliseconds(180))
                guard !Task.isCancelled else { return }
            }
            let scope = await HintScope.current(pid:pid,screen:frame)
            guard !Task.isCancelled else { return }
            var result = [Hint]()
            if let scope {
                if hints, await Hint.requestWebAccessibility(pid) {
                    webStartup = (pid,.now)
                }
                guard !Task.isCancelled else { return }
                if hints, let startup = webStartup, startup.pid == pid {
                    await Hint.waitForWeb(scope,since:startup.start)
                    let current = await HintScope.current(pid:pid,screen:frame)
                    guard !Task.isCancelled else { return }
                    guard current == scope, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else {
                        panel.orderOut(nil)
                        return
                    }
                    webStartup = nil
                    // A preloaded result can contain just the browser toolbar.
                    invalidateHints()
                }
                hintScope = scope
                if hints && !local && canvas.hintMode {
                    // Only read text on explicit invocation, never while preloading or using the grid.
                    let switched = switchedAt
                    linkScan = Task { @MainActor [weak self] in
                        let links = await TextLinks.scan(scope,switchedAt:switched)
                        guard !Task.isCancelled, let self else { return }
                        self.linkScan = nil
                        guard let links, self.panel.isVisible, self.canvas.hintMode, self.hintScope == scope,
                              self.currentWindow() else { return }
                        self.textLinks = links
                        if !self.canvas.loading {
                            self.canvas.present(self.canvas.hints + links.hints,in:scope)
                        }
                    }
                }
                let work = cache.load(scope,preload:false) { [weak self] batch in
                    guard let self, self.hintScope == scope, self.canvas.loading, self.canvas.hintMode,
                          self.panel.isVisible, self.canvas.grid.history.isEmpty,
                          NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return }
                    self.canvas.present(batch,in:scope,preview:true)
                }
                let scanned = await withTaskCancellationHandler(operation:{ await work.value },onCancel:{ work.cancel() })
                guard !Task.isCancelled else { return }
                guard let scanned, !work.isCancelled else { panel.orderOut(nil); return }
                result = scanned.hints
                if hints, !scanned.pages.isEmpty {
                    if #available(macOS 14, *), CGPreflightScreenCaptureAccess() {
                        var normal = [AXUIElement]()
                        for (area,page) in scanned.pages {
                            let resolution = await page.resolve(scope)
                            guard !Task.isCancelled else { return }
                            switch resolution {
                            case .normal:
                                cache.resetZoom(area)
                                normal.append(area)
                            case .verified(let verified):
                                cache.remember(area)
                                result += verified
                            case .unknown:
                                break
                            }
                        }
                        if !normal.isEmpty {
                            let fresh = await Hint.scan(scope) { _ in }
                            guard !Task.isCancelled else { return }
                            guard let fresh else { panel.orderOut(nil); return }
                            result += fresh.hints.filter { hint in
                                hint.webArea.map(normal.contains) == true
                            }
                        }
                        canvas.notice = result.count == scanned.hints.count ? "확대 위치 확인 불가 · 격자 \(self.shortcut)" : ""
                    } else {
                        if #available(macOS 14, *) {
                            canvas.notice = "확대된 본문은 yodaka 화면 기록 허용 필요"
                            _ = CGRequestScreenCaptureAccess()
                        } else {
                            canvas.notice = "확대된 본문은 macOS 14 이상에서 지원합니다"
                        }
                    }
                }
            }
            if let scope {
                let current = await HintScope.current(pid:pid,screen:frame)
                guard !Task.isCancelled else { return }
                guard current == scope else { panel.orderOut(nil); return }
            }
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else {
                panel.orderOut(nil)
                return
            }
            if hints && result.isEmpty {
                await linkScan?.value
                guard !Task.isCancelled else { return }
            }
            canvas.loading = false
            if let scope, hints {
                canvas.present(result + (textLinks?.hints ?? []),in:scope)
            } else {
                canvas.hints = result
            }
            if canvas.hintMode && canvas.choices.isEmpty {
                fallback(canvas.notice.isEmpty ? "격자로 선택하세요" : canvas.notice)
            }
        }
    }
    func fallback(_ reason: String) {
        clearLinks()
        canvas.hintMode = false
        resetHintInput()
        canvas.notice = reason
    }
    func resetHintInput() {
        canvas.prefix = ""
        canvas.hover = false
    }
    private func selectLink(_ link: TextLink, from source: TextLinks, move: Bool, right: Bool) {
        guard let scope = hintScope else { return }
        selectingLink = true
        linkScan = Task { @MainActor [weak self] in
            let valid = await source.contains(link,in:scope)
            guard !Task.isCancelled, let self, self.panel.isVisible, self.hintScope == scope else { return }
            self.selectingLink = false
            guard valid, self.currentWindow() else {
                self.fallback("링크가 변경됐습니다 · \(self.hintShortcut) 다시 탐색")
                return
            }
            if move || right {
                guard let frame = link.frame else { return }
                let point = CGPoint(x:scope.screen.minX+frame.midX,y:scope.screen.minY+frame.midY)
                self.perform(point,hint:nil,moveOnly:move,right:right,double:false,unchanged:true)
                return
            }
            if !NSWorkspace.shared.open(link.url) {
                self.fallback("링크를 열 수 없습니다")
                return
            }
            self.panel.orderOut(nil)
        }
    }

    func hintKey(_ event: NSEvent, screen: NSScreen) {
        guard !selectingLink else { return }
        // Never interpret a copy shortcut as an ordinary C label.
        if event.keyCode == 8 && event.modifierFlags.contains(.command) { return }
        switch event.keyCode {
        case 29,82: // 0 or keypad 0. Recheck the current page if the pinch was missed.
            let areas = Set(canvas.hints.compactMap(\.webArea))
            guard areas.count == 1, let area = areas.first, let scope = hintScope,
                  let url = NSRunningApplication(processIdentifier:scope.pid)?.bundleURL,
                  let browser = Bundle(url:url), Hint.isChromiumBrowser(browser) else { return }
            invalidateHints()
            cache.remember(area)
            show(screen,hints:true)
        case 51:
            if !canvas.prefix.isEmpty { canvas.prefix = "" }
            else if canvas.hover { canvas.hover = false }
            else {
                clearLinks()
                if canvas.loading { canvas.hints = [] }
                canvas.hintMode = false
            }
        case 44: return
        case 49: canvas.hover.toggle()
        default:
            guard !canvas.hints.isEmpty, let key = Hint.keys[event.keyCode] else { return }
            let typed = canvas.prefix + String(key)
            let choices = canvas.choices
            if let match = choices.first(where:{ $0.0 == typed }) {
                let right = event.modifierFlags.contains(.shift)
                if let link = match.1.textLink {
                    guard let source = textLinks else { return }
                    selectLink(link,from:source,move:canvas.hover,right:right)
                } else {
                    finish(screen,moveOnly:canvas.hover,right:right,hint:match.1)
                }
            } else if choices.contains(where:{ $0.0.hasPrefix(typed) }) {
                canvas.prefix = typed
            } else {
                NSSound.beep()
            }
        }
    }
    func resetZoom() {
        capture?.cancel()
        capture = nil
        canvas.snapshot = nil
        canvas.notice = ""
    }
    func zoom(_ screen: NSScreen) {
        if capture != nil || canvas.snapshot != nil { resetZoom(); return }
        guard #available(macOS 14, *) else { canvas.notice = "확대는 macOS 14 이상에서 지원합니다"; return }
        guard CGPreflightScreenCaptureAccess() else {
            canvas.notice = "시스템 설정에서 yodaka 화면 기록 허용 후 다시 시도하세요"
            _ = CGRequestScreenCaptureAccess()
            return
        }
        canvas.notice = "확대 준비 중…"
        capture = Task { @MainActor in
            defer { if !Task.isCancelled { self.capture = nil } }
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false,onScreenWindowsOnly:true)
                guard !Task.isCancelled else { return }
                let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32
                guard let display = content.displays.first(where: { $0.displayID == id }) else {
                    self.canvas.notice = "화면을 찾을 수 없습니다"; return
                }
                let own = content.applications.filter { $0.processID == getpid() }
                let filter = SCContentFilter(display:display,excludingApplications:own,exceptingWindows:[])
                let config = SCStreamConfiguration()
                config.showsCursor = false
                config.width = Int(screen.frame.width * screen.backingScaleFactor)
                config.height = Int(screen.frame.height * screen.backingScaleFactor)
                let image = try await SCScreenshotManager.captureImage(contentFilter:filter,configuration:config)
                guard !Task.isCancelled else { return }
                self.canvas.snapshot = NSImage(cgImage:image,size:screen.frame.size)
                self.canvas.notice = ""
            } catch {
                if !Task.isCancelled { self.canvas.notice = "확대 실패 · 화면 기록 권한 확인 후 0으로 재시도" }
            }
        }
    }
    func key(_ event: NSEvent) {
        guard let screen = target else { return }
        // The slash key is outside the hint alphabet. Leave grid subdivision intact.
        if event.keyCode == 44, canvas.hintMode || scrolling != nil,
           event.modifierFlags.intersection([.control,.option,.command]).isEmpty {
            guard !event.isARepeat, canvas.notice.isEmpty else { return }
            scrolling?.stop()
            canvas.toggleHelp()
            return
        }
        if let scrolling { scrollKey(event,session:scrolling); return }
        let code = event.keyCode
        if event.isARepeat && !(123...126).contains(code) { return }
        if canvas.hintMode && code != 53 && code != 48 { hintKey(event,screen:screen); return }
        if capture == nil { canvas.notice = "" }
        let shift = event.modifierFlags.contains(.shift)
        let step: CGFloat = shift ? 10 : 1
        switch code {
        case 53: panel.orderOut(nil)
        case 48:
            let screens = NSScreen.screens
            if let i = screens.firstIndex(of:screen) { show(screens[(i+1)%screens.count],hints:canvas.hintMode) }
        case 44 where !canvas.grid.history.isEmpty:
            if canvas.loading || !canvas.choices.isEmpty {
                resetZoom()
                canvas.hintMode = true
            } else {
                canvas.notice = "이 영역에 대상이 없어요"
            }
        case 51: _ = canvas.grid.history.popLast()
        case 123: canvas.grid.move(-step,0)
        case 124: canvas.grid.move(step,0)
        case 125: canvas.grid.move(0,step)
        case 126: canvas.grid.move(0,-step)
        case 29: zoom(screen)
        case 46 where !canvas.grid.history.isEmpty: zoom(screen)
        case 36,76,49:
            finish(screen,moveOnly:code == 49,right:shift,double:event.modifierFlags.contains(.option),hint:canvas.snap)
        default:
            if canvas.grid.select(code), event.modifierFlags.contains(.control) { finish(screen) }
        }
    }
    private func currentWindow() -> Bool {
        guard let scope = hintScope, NSWorkspace.shared.frontmostApplication?.processIdentifier == scope.pid,
              let window = Hint.focusedWindow(scope.pid), CFEqual(window,scope.window) else { return false }
        return Hint.document(window) == scope.document
    }
    func finish(_ screen: NSScreen, moveOnly: Bool = false, right: Bool = false, double: Bool = false, hint: Hint? = nil) {
        let point = quartzPoint(hint?.center ?? canvas.grid.center,screen:screen)
        invalidateHints()
        scan?.cancel()
        canvas.loading = false
        if let proof = hint?.proof, let scope = hintScope, !checking {
            scan = Task { @MainActor in
                let unchanged = await proof.unchanged(scope)
                guard !Task.isCancelled else { return }
                self.perform(point,hint:hint,moveOnly:moveOnly,right:right,double:double,unchanged:unchanged)
            }
            return
        }
        perform(point,hint:hint,moveOnly:moveOnly,right:right,double:double,unchanged:hint?.proof == nil)
    }
    private func perform(_ point: CGPoint, hint: Hint?, moveOnly: Bool, right: Bool, double: Bool, unchanged: Bool) {
        if let hint, !checking {
            switch hint.select(moveOnly:moveOnly,right:right,double:double,
                               current:currentWindow,valid:{ unchanged && hint.stillValid(at:point) },press:Hint.press) {
            case .invalid:
                canvas.hints = []
                fallback("대상이 변경되어 중단했습니다 · \(hintShortcut) 다시 탐색")
                return
            case .failed:
                canvas.hints = []
                fallback("대상을 선택할 수 없습니다 · \(hintShortcut) 다시 탐색")
                return
            case .pressed:
                panel.orderOut(nil)
                return
            case .pointer: break
            }
        }
        panel.orderOut(nil)
        if checking { checkedPoint = point; return }
        if !moveOnly && !CGPreflightPostEventAccess() { permission(); return }
        CGWarpMouseCursorPosition(point)
        if moveOnly { return }
        let count = !right && double ? 2 : 1
        for i in 1...count {
            for type: CGEventType in [right ? .rightMouseDown : .leftMouseDown,right ? .rightMouseUp : .leftMouseUp] {
                let click = CGEvent(mouseEventSource:nil,mouseType:type,mouseCursorPosition:point,mouseButton:right ? .right : .left)
                click?.flags = []
                click?.setIntegerValueField(.mouseEventClickState,value:Int64(i))
                click?.post(tap:.cghidEventTap)
            }
        }
    }
}
