import AppKit
import Carbon

struct ScrollMotion {
    private(set) var held: UInt16?
    private(set) var direction: Int32 = 0
    private(set) var repeating = false

    mutating func stop() { self = ScrollMotion() }

    mutating func release(_ code: UInt16) {
        if code == held { stop() }
    }

    // Only a fresh press can start movement. Repeats from the entry shortcut
    // or a previous pane must never start a new gesture.
    mutating func press(_ code: UInt16, repeated: Bool, fast: Bool, height: CGFloat?) -> Int32? {
        if repeated {
            if held == code { repeating = true }
            return nil
        }
        let sign: Int32
        switch Int(code) {
        case kVK_ANSI_J,kVK_DownArrow: sign = -1
        case kVK_ANSI_K,kVK_UpArrow: sign = 1
        case kVK_ANSI_D,kVK_ANSI_U:
            stop()
            guard let height else { return nil }
            return (code == kVK_ANSI_D ? -1 : 1) * Int32((height/2).rounded())
        default: return nil
        }
        held = code
        direction = sign
        repeating = false
        return sign * (fast ? 120 : 60)
    }

    func tick(elapsed: TimeInterval, fast: Bool) -> Int32 {
        guard repeating else { return 0 }
        let speed: Double = fast ? 1200 : 600
        return direction * Int32((min(0.04,max(0,elapsed))*speed).rounded())
    }
}

@MainActor
final class ScrollSession {
    static let marker = Int64.random(in:1...Int64.max)
    var targets = [ScrollTarget]()
    var index = 0
    var selected: ScrollTarget? { targets.isEmpty ? nil : targets[index] }
    var motion = ScrollMotion()
    var movement: Task<Void,Never>?

    func stop() {
        motion.stop()
        movement?.cancel()
        movement = nil
    }

    func cycle(backwards: Bool) {
        stop()
        guard !targets.isEmpty else { return }
        index = (index + (backwards ? -1 : 1) + targets.count) % targets.count
    }

    static func wheel(_ delta: Int32, at point: CGPoint) -> CGEvent? {
        guard let wheel = CGEvent(scrollWheelEvent2Source:nil,units:.pixel,wheelCount:1,
                                  wheel1:delta,wheel2:0,wheel3:0) else { return nil }
        wheel.location = point
        wheel.flags = []
        wheel.setIntegerValueField(.eventSourceUserData,value:marker)
        return wheel
    }
}

extension Controller {
    func toggleScroll() {
        statusMenu?.orderOut(nil)
        if scrolling != nil { panel.orderOut(nil); return }
        guard let screen = panel.isVisible ? target : NSScreen.main,
              let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return }
        let manual = panel.isVisible && !canvas.hintMode && !canvas.grid.history.isEmpty
            ? quartzPoint(canvas.snap?.center ?? canvas.grid.center,screen:screen) : nil
        invalidateHints()
        clearSelection()
        target = screen
        let session = ScrollSession()
        scrolling = session
        panel.setFrame(screen.frame,display:false,animate:false)
        canvas.scroll = ScrollDisplay()
        canvas.notice = "스크롤 영역 찾는 중…"
        panel.makeKeyAndOrderFront(nil)
        guard pid != getpid() else { canvas.notice = "스크롤할 창을 먼저 선택하세요"; return }
        guard AXIsProcessTrusted(), CGPreflightPostEventAccess() else {
            canvas.notice = "스크롤하려면 손쉬운 사용 권한을 허용하세요"
            return
        }
        let frame = CGRect(origin:quartzPoint(.zero,screen:screen),size:screen.frame.size)
        scan = Task { @MainActor in
            let started = await Hint.requestWebAccessibility(pid)
            guard !Task.isCancelled else { return }
            if started { webStartup = (pid,.now) }
            guard let scope = await HintScope.current(pid:pid,screen:frame) else {
                if !Task.isCancelled { self.canvas.notice = "스크롤할 창을 찾지 못했습니다" }
                return
            }
            if !Task.isCancelled, manual == nil, let startup = webStartup, startup.pid == pid {
                canvas.notice = "웹 접근성 준비 중…"
                await Hint.waitForWeb(scope,since:startup.start)
                guard !Task.isCancelled else { return }
                webStartup = nil
            }
            let regions = await ScrollTarget.find(in:scope,at:manual)
            guard !Task.isCancelled, scrolling === session else { return }
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else {
                panel.orderOut(nil)
                return
            }
            session.targets = regions
            if regions.isEmpty {
                canvas.notice = manual == nil ? "영역을 찾지 못했습니다 · \(shortcut)로 지점 지정" : "현재 창 안의 지점을 선택하세요"
            } else {
                displayScroll(session)
            }
        }
    }

    private func displayScroll(_ session: ScrollSession) {
        guard let region = session.selected else { return }
        let origin = region.scope.screen.origin
        canvas.notice = ""
        canvas.scroll = ScrollDisplay(
            frame:region.manual ? nil : region.frame.offsetBy(dx:-origin.x,dy:-origin.y),
            point:region.manual ? CGPoint(x:region.point.x-origin.x,y:region.point.y-origin.y) : nil,
            index:session.index,count:session.targets.count)
    }

    func scrollKey(_ event: NSEvent, session: ScrollSession) {
        let code = event.keyCode
        if code == kVK_Escape { panel.orderOut(nil); return }
        let flags = event.modifierFlags
        guard flags.intersection([.command,.control,.option]).isEmpty else { session.stop(); return }
        guard let region = session.selected else { return }
        if code == kVK_Tab {
            if !event.isARepeat {
                session.cycle(backwards:flags.contains(.shift))
                displayScroll(session)
            }
            return
        }
        let wasRepeating = session.motion.repeating
        let step = session.motion.press(code,repeated:event.isARepeat,fast:flags.contains(.shift),
                                        height:region.manual ? nil : region.frame.height)
        if let step {
            session.movement?.cancel()
            session.movement = Task { @MainActor in
                _ = await sendScroll(step,to:region,session:session)
            }
        } else if !wasRepeating && session.motion.repeating {
            session.movement?.cancel()
            session.movement = Task { @MainActor in
                var previous = ProcessInfo.processInfo.systemUptime - 1.0/60
                while !Task.isCancelled, session.motion.held == code,
                      CGEventSource.keyState(.combinedSessionState,key:code) {
                    let now = ProcessInfo.processInfo.systemUptime
                    let flags = NSEvent.modifierFlags
                    guard flags.intersection([.command,.control,.option]).isEmpty else { break }
                    let delta = session.motion.tick(elapsed:now-previous,fast:flags.contains(.shift))
                    previous = now
                    guard await sendScroll(delta,to:region,session:session) else { break }
                    let remaining = 1.0/60 - (ProcessInfo.processInfo.systemUptime-now)
                    if remaining > 0 { try? await Task.sleep(for:.seconds(remaining)) }
                }
                if !Task.isCancelled { session.motion.stop() }
            }
        }
    }

    private func sendScroll(_ delta: Int32, to region: ScrollTarget, session: ScrollSession) async -> Bool {
        guard !Task.isCancelled else { return false }
        let started = ContinuousClock.now
        let state = await region.state(for:delta)
        guard !Task.isCancelled, scrolling === session, panel.isKeyWindow else { return false }
        guard ContinuousClock.now - started < .milliseconds(200), state != .invalid,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == region.scope.pid else {
            panel.orderOut(nil)
            return false
        }
        guard state == .ready, let wheel = ScrollSession.wheel(delta,at:region.point) else {
            session.motion.stop()
            return false
        }
        if !checking {
            wheel.post(tap:.cgSessionEventTap)
            lastScroll = .now
        }
        return true
    }
}
