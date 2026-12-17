import AppKit
import Carbon

struct ScrollMotion {
    // Round cumulative travel, so a tap covers the same distance at 60 and 120 Hz.
    private struct Step {
        let distance: Int32
        enum Curve { case line, page, instant }
        let curve: Curve
        var elapsed: TimeInterval = 0
        var sent: Int32 = 0
        var brake: TimeInterval?

        mutating func advance(_ dt: TimeInterval, holding: Bool) -> Int32 {
            // Reach 600 points/s in 40 ms. A tap eases to the same endpoint
            // as the initial 120 ms of a hold, without jumping on key-up.
            if !holding && brake == nil { brake = max(0.06,elapsed) }
            elapsed += dt
            let progress: Double
            switch curve {
            case .instant:
                progress = 1
            case .page:
                let x = min(1,elapsed/0.22)
                progress = x*x*(3-2*x)
            case .line:
                if elapsed < 0.04 {
                    progress = 0.2 * pow(elapsed/0.04,2)
                } else if let brake, elapsed > brake, brake < ScrollMotion.rampDuration {
                    let remaining = ScrollMotion.rampDuration-brake
                    let x = min(1,(elapsed-brake)/(2*remaining))
                    progress = 1 - 10*remaining*(1-x)*(1-x)
                } else {
                    progress = min(1,10*(elapsed-0.02))
                }
            }
            let next = Int32((Double(distance)*progress).rounded())
            defer { sent = next }
            return next - sent
        }
    }

    static func jumpProgress(_ fraction: Double, web: Bool) -> Double {
        // Web panes rarely expose the distance. Start slowly even for a long document.
        web ? pow(fraction,5) : fraction*fraction*(3-2*fraction)
    }

    private static let rampDuration = 0.12
    private var steps = [Step]()
    private var remainder = 0.0
    private(set) var held: UInt16?
    private(set) var direction: Int32 = 0
    var cruising: Bool { steps.isEmpty && held != nil }
    var moving: Bool { !steps.isEmpty || held != nil }

    mutating func release(_ code: UInt16) {
        if code == held { held = nil }
    }

    static func direction(for code: UInt16) -> Int32? {
        switch Int(code) {
        case kVK_ANSI_J,kVK_DownArrow,kVK_ANSI_D: -1
        case kVK_ANSI_K,kVK_UpArrow,kVK_ANSI_U: 1
        default: nil
        }
    }

    mutating func press(_ code: UInt16, height: CGFloat?, animated: Bool, continuous: Bool) {
        guard let sign = Self.direction(for:code) else { return }
        let page = code == kVK_ANSI_D || code == kVK_ANSI_U
        let distance: Int32
        if page {
            guard let height else { return }
            distance = Int32((height/2).rounded())
        } else {
            distance = 60
        }
        if direction != sign { self = ScrollMotion() }
        direction = sign
        held = !page && continuous ? code : nil
        let curve: Step.Curve = animated ? (page ? .page : .line) : .instant
        steps.append(Step(distance:sign*distance,curve:curve))
    }

    mutating func tick(elapsed: TimeInterval) -> Int32 {
        let dt = min(0.032,max(0,elapsed))
        var delta: Int32 = 0
        var cruiseTime = dt
        if let latest = steps.last {
            // The last frame of the ramp can also contain part of the cruise.
            // Carry that fraction through instead of leaving a short step.
            cruiseTime = min(dt,max(0,latest.elapsed + dt - Self.rampDuration))
            for i in steps.indices {
                delta += steps[i].advance(dt,holding:held != nil && i == steps.count-1)
            }
            let holding = held != nil
            steps.removeAll { $0.sent == $0.distance && (!holding || $0.elapsed >= Self.rampDuration) }
        }
        if held != nil && cruiseTime > 0 {
            let travel = cruiseTime * 600 + remainder
            remainder = travel - travel.rounded()
            delta += direction * Int32(travel.rounded())
        }
        return delta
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

    private var firstG: TimeInterval?

    func jumpDirection(for key: UInt16, shifted: Bool, at time: TimeInterval) -> Int32? {
        let previous = firstG
        firstG = nil
        guard key == kVK_ANSI_G else { return nil }
        stop()
        if shifted { return -1 }
        if let previous, (0...0.8).contains(time-previous) { return 1 }
        firstG = time
        return nil
    }

    func stop() {
        firstG = nil
        motion = ScrollMotion()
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
        // Ignore repeats from the entry hotkey and any previously selected pane.
        guard !event.isARepeat else { return }
        if let direction = session.jumpDirection(for:code,shifted:flags.contains(.shift),at:event.timestamp) {
            session.movement = Task { @MainActor in
                defer { if !Task.isCancelled { session.movement = nil } }
                await jump(direction,in:region,session:session)
            }
            return
        }
        guard let sign = ScrollMotion.direction(for:code), let screen = target else { return }
        if sign != session.motion.direction { session.stop() }
        let delay = NSEvent.keyRepeatDelay
        session.motion.press(code,height:region.manual ? nil : region.frame.height,
                             animated:!NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
                             continuous:delay > 0 && delay < 2)
        guard session.motion.moving, session.movement == nil else { return }
        session.movement = Task { @MainActor in
            guard !Task.isCancelled else { return }
            let frames = DisplayFrames(screen:screen)
            defer {
                frames.stop()
                if !Task.isCancelled { session.movement = nil }
            }
            var previous: TimeInterval?
            for await now in frames.ticks {
                guard !Task.isCancelled, scrolling === session, panel.isKeyWindow else { return }
                let flags = NSEvent.modifierFlags
                guard flags.intersection([.command,.control,.option]).isEmpty else { session.stop(); return }
                if let key = session.motion.held, !CGEventSource.keyState(.combinedSessionState,key:key) {
                    session.motion.release(key)
                }
                let elapsed = previous.map { now-$0 } ?? 1.0/Double(max(60,screen.maximumFramesPerSecond))
                let delta = session.motion.tick(elapsed:elapsed)
                previous = now
                if delta != 0 {
                    guard await sendScroll(delta,to:region,session:session) else { return }
                }
                if !session.motion.moving { return }
            }
        }
    }

    private func checkedState(_ delta: Int32, in region: ScrollTarget, session: ScrollSession,
                              jumping: Bool) async -> ScrollTarget.State {
        guard !Task.isCancelled else { return .invalid }
        let started = ContinuousClock.now
        let state = await region.state(for:delta,jumping:jumping)
        guard !Task.isCancelled, scrolling === session, panel.isKeyWindow else { return .invalid }
        guard NSEvent.modifierFlags.intersection([.command,.control,.option]).isEmpty else {
            session.stop()
            return .invalid
        }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == region.scope.pid else {
            panel.orderOut(nil)
            return .invalid
        }
        return applyScrollState(state,elapsed:ContinuousClock.now - started,session:session)
    }

    func applyScrollState(_ state: ScrollTarget.State, elapsed: Duration, session: ScrollSession) -> ScrollTarget.State {
        switch state {
        case .invalid: panel.orderOut(nil)
        case .ready where elapsed < .milliseconds(200): break
        case .paused, .ready:
            session.stop()
            return .paused
        }
        return state
    }

    private func sendScroll(_ delta: Int32, to region: ScrollTarget, session: ScrollSession) async -> Bool {
        guard case .ready = await checkedState(delta,in:region,session:session,jumping:false) else { return false }
        return postWheel(delta,to:region)
    }

    @discardableResult
    private func postWheel(_ delta: Int32, to region: ScrollTarget) -> Bool {
        guard let wheel = ScrollSession.wheel(delta,at:region.point) else { return false }
        if !checking {
            wheel.post(tap:.cgSessionEventTap)
            lastScroll = .now
        }
        return true
    }

    private func jump(_ direction: Int32, in region: ScrollTarget, session: ScrollSession) async {
        guard case .ready(let bar) = await checkedState(direction,in:region,session:session,jumping:true),
              !checking, let screen = target else { return }
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        func animate(_ duration: TimeInterval, _ update: (Double) async -> Bool) async -> Bool {
            if reduced { return await update(1) }
            let frames = DisplayFrames(screen:screen)
            defer { frames.stop() }
            let began = CACurrentMediaTime()
            for await now in frames.ticks {
                guard !Task.isCancelled else { return false }
                let fraction = min(1,max(0,(now-began)/duration))
                guard await update(ScrollMotion.jumpProgress(fraction,web:region.web)) else { return false }
                if fraction == 1 { return true }
            }
            return false
        }

        if !region.web, let bar {
            // A terminal scrollbar may control unrelated scrollback. Probe it first.
            guard postWheel(direction * 60,to:region) else { return }
            try? await Task.sleep(for:.milliseconds(75))
            guard case .ready(let current) = await checkedState(direction,in:region,session:session,jumping:true),
                  let current, current.element == bar.element else { return }
            if direction > 0 ? current.value < bar.value : current.value > bar.value {
                if current.value == current.end(for:direction) { return }
                var writable = true
                _ = await animate(0.28) { progress in
                    guard case .ready(let next) = await checkedState(direction,in:region,session:session,jumping:true),
                          next?.element == current.element else { return false }
                    writable = current.move(direction,progress:progress)
                    if writable { lastScroll = .now }
                    return writable
                }
                if writable { return }
            }
        }

        let deadline = ContinuousClock.now + .seconds(1)
        func travel(_ points: Int32, over duration: TimeInterval, limit: Int32 = .max) async -> Bool {
            var sent: Int32 = 0
            return await animate(duration) { progress in
                let next = Int32((Double(points)*progress).rounded())
                // Keep terminal events bounded on slow frames and with Reduce Motion.
                while sent < next {
                    let delta = min(limit,next-sent)
                    guard ContinuousClock.now < deadline,
                          await sendScroll(direction * delta,to:region,session:session) else { return false }
                    sent += delta
                    if sent < next { try? await Task.sleep(for:.milliseconds(35)) }
                }
                return true
            }
        }
        if region.web {
            _ = await travel(300_000,over:0.46)
            return
        }
        // Only extend the bounded terminal jump after scrollback has refreshed.
        let initial = await region.textLength()
        guard await travel(6_000,over:0.22,limit:1_500), let initial else { return }
        try? await Task.sleep(for:.milliseconds(320))
        guard let length = await region.textLength(), length != initial else { return }
        _ = await travel(21_000,over:0.3,limit:3_000)
    }
}
