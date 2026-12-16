import AppKit
import Carbon
import ScreenCaptureKit

func quartzPoint(_ p: CGPoint, screen: NSScreen) -> CGPoint {
    CGPoint(x:screen.frame.minX+p.x, y:NSScreen.screens[0].frame.maxY-screen.frame.maxY+p.y)
}

@MainActor final class Controller: NSObject, NSApplicationDelegate, NSTextFieldDelegate {
    let item = NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
    let panel = Overlay(contentRect:.zero,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
    let canvas = Canvas()
    var target: NSScreen?
    var hotKey: EventHotKeyRef?
    var hintHotKey: EventHotKeyRef?
    var shortcut = "⌃⌘G"
    var hintShortcut = "⌃⌘E"
    var search: NSTextField { canvas.search }
    let cache = HintCache()
    var preload: Task<Void,Never>?
    var scan: Task<Void,Never>?
    var hintScope: HintScope?
    var webStartup: (pid: pid_t, start: ContinuousClock.Instant)?
    var columns = UserDefaults.standard.integer(forKey:"columns")
    var capture: Task<Void,Never>?
    var checkedPoint: CGPoint?
    let checking = CommandLine.arguments.contains("--check")

    func applicationDidFinishLaunching(_ notification: Notification) {
        if !(3...5).contains(columns) { columns = 4 }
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
        search.placeholderString = "이름 검색 · ↵ 선택 · Esc 취소"
        search.bezelStyle = .roundedBezel
        search.delegate = self
        search.isHidden = true
        canvas.addSubview(search)
        panel.handle = { [weak self] in self?.key($0) }
        let bird = NSImage(named:"YodakaTemplate")
        bird?.isTemplate = true
        bird?.accessibilityDescription = "yodaka"
        item.button?.image = bird ?? NSImage(systemSymbolName:"square.grid.3x3",accessibilityDescription:"yodaka")
        if checking { check(); return }
        if CommandLine.arguments.contains("--permissions") {
            print("Accessibility=\(AXIsProcessTrusted()) PostEvent=\(CGPreflightPostEventAccess()) ScreenCapture=\(CGPreflightScreenCaptureAccess())")
            NSApp.terminate(nil)
            return
        }
        NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(applicationSwitched(_:)),
            name:NSWorkspace.didActivateApplicationNotification,object:nil)
        NSEvent.addGlobalMonitorForEvents(matching:[.flagsChanged,.scrollWheel,.magnify,.smartMagnify,.leftMouseDown,.rightMouseDown,.otherMouseDown]) { [weak self] event in
            guard let self else { return }
            if event.type == .flagsChanged {
                if event.modifierFlags.intersection([.command,.control,.option,.shift]) == [.control,.command] {
                    self.prepareHints()
                }
            } else {
                self.invalidateScreen()
                if event.type == .smartMagnify || event.type == .magnify,
                   let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
                   let point = CGEvent(source:nil)?.location {
                    self.cache.magnified(at:point,pid:pid)
                }
            }
        }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetApplicationEventTarget(), { _,event,context in
            var hotKeyID = EventHotKeyID()
            guard let context, let event,
                  GetEventParameter(event,EventParamName(kEventParamDirectObject),EventParamType(typeEventHotKeyID),
                                    nil,MemoryLayout<EventHotKeyID>.size,nil,&hotKeyID) == noErr,
                  hotKeyID.signature == 0x4B54494C else { return OSStatus(eventNotHandledErr) }
            Unmanaged<Controller>.fromOpaque(context).takeUnretainedValue().toggleMode(hints:hotKeyID.id == 2)
            return noErr
        },1,&spec,Unmanaged.passUnretained(self).toOpaque(),nil)
        if status != noErr || RegisterEventHotKey(UInt32(kVK_ANSI_G),UInt32(controlKey | cmdKey),
            EventHotKeyID(signature:0x4B54494C,id:1),GetApplicationEventTarget(),0,&hotKey) != noErr {
            shortcut = "단축키 등록 실패"
        }
        if status != noErr || RegisterEventHotKey(UInt32(kVK_ANSI_E),UInt32(controlKey | cmdKey),
            EventHotKeyID(signature:0x4B54494C,id:2),GetApplicationEventTarget(),0,&hintHotKey) != noErr {
            hintShortcut = "단축키 등록 실패"
        }
        menu()
        print("yodaka \(shortcut)  \(hintShortcut)")
        fflush(stdout)
    }
    func menu() {
        let m = NSMenu()
        m.addItem(withTitle:"영역 선택    \(shortcut)",action:#selector(toggle),keyEquivalent:"")
        m.addItem(withTitle:"클릭 대상 선택    \(hintShortcut)",action:#selector(toggleHints),keyEquivalent:"")
        m.addItem(withTitle:"클릭 권한 설정…",action:#selector(permission),keyEquivalent:"")
        m.addItem(.separator())
        for n in 3...5 {
            let option = m.addItem(withTitle:"세부 영역  \(n) × 3    " + String(rows[0].prefix(n)),action:#selector(layout(_:)),keyEquivalent:"")
            option.tag = n
            option.state = n == columns ? .on : .off
        }
        m.addItem(.separator())
        m.addItem(withTitle:"yodaka 종료",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        for entry in m.items where entry.keyEquivalent != "q" { entry.target = self }
        item.menu = m
    }
    @objc func layout(_ sender: NSMenuItem) {
        columns = sender.tag
        UserDefaults.standard.set(columns,forKey:"columns")
        menu()
    }
    @objc func permission() {
        if !CGPreflightPostEventAccess() { _ = CGRequestPostEventAccess() }
        NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
    @objc func applicationSwitched(_ notification: Notification) { invalidateScreen() }
    func invalidateScreen() {
        invalidateHints()
        guard panel.isVisible, canvas.loading else { return }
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
        if panel.isVisible && canvas.hintMode == hints { panel.orderOut(nil); return }
        if let screen = panel.isVisible ? target : NSScreen.main { show(screen,hints:hints) }
    }
    func clearSelection() {
        scan?.cancel()
        scan = nil
        hintScope = nil
        canvas.preparingWeb = false
        canvas.loading = false
        canvas.hints = []
        canvas.hintMode = false
        resetSearch()
        resetZoom()
    }
    func show(_ screen: NSScreen, hints: Bool = false) {
        clearSelection()
        target = screen
        panel.setFrame(screen.frame,display:false,animate:false)
        canvas.grid = Grid(bounds:CGRect(origin:.zero,size:screen.frame.size),columns:columns)
        canvas.hintMode = hints
        let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier
        panel.makeKeyAndOrderFront(nil)
        guard !checking else { return }
        guard AXIsProcessTrusted(), let pid, pid != getpid() else {
            if hints { fallback("손쉬운 사용 권한과 활성 창을 확인하세요") }
            return
        }
        let frame = CGRect(origin:quartzPoint(.zero,screen:screen),size:screen.frame.size)
        canvas.loading = true
        scan = Task { @MainActor [self] in
            let scope = await HintScope.current(pid:pid,screen:frame)
            guard !Task.isCancelled else { return }
            var result = [Hint]()
            if let scope {
                if hints, await Hint.requestWebAccessibility(pid) {
                    webStartup = (pid,.now)
                }
                guard !Task.isCancelled else { return }
                if hints, let startup = webStartup, startup.pid == pid {
                    canvas.preparingWeb = true
                    await Hint.waitForWeb(scope,since:startup.start)
                    let current = await HintScope.current(pid:pid,screen:frame)
                    guard !Task.isCancelled else { return }
                    canvas.preparingWeb = false
                    guard current == scope, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else {
                        panel.orderOut(nil)
                        return
                    }
                    webStartup = nil
                    // A preloaded result can contain just the browser toolbar.
                    invalidateHints()
                }
                hintScope = scope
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
                        canvas.notice = "확대된 본문 확인 중…    Esc 취소"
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
                        canvas.notice = result.count == scanned.hints.count ? "확대 위치 확인 불가 · 격자 ⌃⌘G" : ""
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
            canvas.loading = false
            if let scope, hints {
                canvas.present(result,in:scope)
            } else {
                canvas.hints = result
            }
            if canvas.hintMode && canvas.choices.isEmpty && canvas.query.isEmpty {
                fallback(canvas.notice.isEmpty ? "인식된 대상 없음 · 격자 선택" : canvas.notice)
            }
        }
    }
    func fallback(_ reason: String) {
        canvas.hintMode = false
        resetSearch()
        canvas.notice = reason
    }
    func resetSearch() {
        if !search.isHidden {
            panel.makeFirstResponder(nil)
            search.isHidden = true
        }
        search.stringValue = ""
        canvas.query = ""
        canvas.prefix = ""
        canvas.hover = false
    }
    func controlTextDidChange(_ obj: Notification) {
        canvas.query = search.stringValue
    }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        if command == #selector(NSResponder.cancelOperation(_:)) {
            resetSearch()
            return true
        }
        if command == #selector(NSResponder.insertNewline(_:)) {
            canvas.query = search.stringValue
            let matches = canvas.choices
            if matches.count == 1, let screen = target {
                finish(screen,moveOnly:canvas.hover,hint:matches[0].1)
            } else if !matches.isEmpty {
                panel.makeFirstResponder(nil)
                search.isHidden = true
            } else {
                NSSound.beep()
            }
            return true
        }
        return false
    }
    func hintKey(_ event: NSEvent, screen: NSScreen) {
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
            else if !canvas.query.isEmpty || canvas.hover { resetSearch() }
            else {
                if canvas.loading { canvas.hints = [] }
                canvas.hintMode = false
            }
        case 44:
            canvas.prefix = ""
            search.frame = CGRect(x:canvas.bounds.midX-160,y:38,width:320,height:28)
            search.isHidden = false
            panel.makeFirstResponder(search)
        case 49: canvas.hover.toggle()
        default:
            guard !canvas.hints.isEmpty, let key = Hint.keys[event.keyCode] else { return }
            let typed = canvas.prefix + String(key)
            let choices = canvas.choices
            if let match = choices.first(where:{ $0.0 == typed }) {
                finish(screen,moveOnly:canvas.hover,right:event.modifierFlags.contains(.shift),hint:match.1)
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
        canvas.notice = "확대 준비 중    0 취소"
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
                canvas.notice = "이 영역에 인식된 대상 없음 · 격자 선택"
            }
        case 51: _ = canvas.grid.history.popLast()
        case 18,19,20:
            let option = NSMenuItem()
            option.tag = Int(code)-15
            layout(option)
            canvas.grid.columns = columns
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
