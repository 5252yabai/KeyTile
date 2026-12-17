import AppKit

@MainActor
func checkScrolling() {
    checkThreadPane()
    checkFileTreePane()
    var motion = ScrollMotion()
    func press(_ code: UInt16, height: CGFloat? = 480, animated: Bool = true) {
        motion.press(code,height:height,animated:animated,continuous:true)
    }
    func finish(_ hz: Double) -> [Int32] {
        var values = [Int32]()
        while motion.moving {
            precondition(values.count < 100)
            values.append(motion.tick(elapsed:1/hz))
        }
        return values
    }
    for hz: Double in [60,90,120,144] {
        for web in [false,true] {
            let frames = Int(hz * (web ? 0.46 : 0.28))
            let progress = (0...frames).map { ScrollMotion.jumpProgress(Double($0)/Double(frames),web:web) }
            precondition(progress.first == 0 && progress.last == 1)
            precondition(zip(progress,progress.dropFirst()).allSatisfy { $0 < $1 })
            if web { precondition(progress[frames/4] * 300_000 < 400) }
            else { precondition(progress[1] < 0.02 && progress[frames-1] > 0.98) }
        }
        press(38)
        motion.release(38)
        let tap = finish(hz)
        precondition(tap.count > 4 && tap.max()! <= 0 && tap.min()! >= -11 && tap.reduce(0,+) == -60)
        press(40)
        motion.release(40)
        precondition(finish(hz).reduce(0,+) == 60)
        for code: UInt16 in [2,32] {
            press(code)
            let page = finish(hz)
            precondition(page.count > 8 && page.reduce(0,+) == (code == 2 ? -240 : 240))
        }
        press(125)
        let hold = (0..<Int(hz)).map { _ in motion.tick(elapsed:1/hz) }
        precondition(motion.cruising && hold.reduce(0,+) == -588)
        precondition(hold.dropFirst(5).allSatisfy { $0 < 0 })
        precondition(motion.tick(elapsed:0.02) == -12)
        precondition(abs(motion.tick(elapsed:2)) <= 20)
        motion.release(125)
        precondition(!motion.moving && motion.tick(elapsed:0.02) == 0)
    }
    // Releasing partway through the initial ramp cannot skip or add distance.
    for releaseFrame in 0...7 {
        press(38)
        let first = (0..<releaseFrame).map { _ in motion.tick(elapsed:1/60) }
        motion.release(38)
        let values = first + finish(60)
        precondition(values.reduce(0,+) == -60 && values.allSatisfy { $0 >= -11 && $0 <= 0 })
    }
    press(2,height:nil)
    precondition(!motion.moving)
    press(38)
    let start = motion.tick(elapsed:0.02)
    motion.release(38)
    press(38)
    motion.release(38)
    precondition(start + finish(60).reduce(0,+) == -120)
    press(2)
    precondition(motion.tick(elapsed:0.02) < 0)
    press(126)
    motion.release(38)
    precondition(motion.held == 126)
    motion.release(126)
    precondition(finish(60).reduce(0,+) == 60)
    press(2,animated:false)
    precondition(motion.tick(elapsed:0.01) == -240 && !motion.moving)
    motion.press(38,height:nil,animated:true,continuous:false)
    precondition(finish(60).reduce(0,+) == -60)
    let scope = HintScope(pid:740000,screen:CGRect(x:-900,y:100,width:900,height:800),
                          window:AXUIElementCreateApplication(740000))
    func region(_ id: pid_t, _ x: Int, _ width: Int, _ height: Int) -> ScrollTarget {
        let frame = CGRect(x:x,y:120,width:width,height:height)
        return ScrollTarget(scope:scope,focus:nil,element:AXUIElementCreateApplication(id),frame:frame,
                            point:CGPoint(x:frame.midX,y:frame.midY),windowBounds:scope.screen)
    }
    let left = region(740001,-900,240,620)
    let main = region(740002,-660,660,620)
    let editor = region(740003,-660,660,80)
    let panes = [main,editor,left]
    let clipped = CGRect(x:main.frame.minX,y:main.frame.maxY,width:0,height:0)
    precondition(ScrollTarget.overflows(clipped,in:main.frame))
    precondition(!ScrollTarget.overflows(main.frame.insetBy(dx:5,dy:16),in:main.frame))
    let session = ScrollSession()
    session.targets = ScrollTarget.ordered(panes,focusedPath:[editor.element!,left.element!])
    precondition(session.selected?.element == left.element)
    session.targets = ScrollTarget.ordered(panes,focusedPath:[editor.element!])
    precondition(session.selected?.element == main.element)
    session.motion.press(38,height:nil,animated:true,continuous:true)
    session.cycle(backwards:true)
    precondition(session.motion.held == nil && session.index == 2)
    session.cycle(backwards:false)
    precondition(session.selected?.element == main.element)
    func key(_ time: Double, _ code: UInt16 = 5, shift: Bool = false) -> Int32? {
        session.jumpDirection(for:code,shifted:shift,at:time)
    }
    precondition(key(0) == nil && key(0.25) == 1)
    precondition(key(1,shift:true) == -1)
    precondition(key(2) == nil && key(3) == nil && key(3.1,38) == nil && key(3.2) == nil)
    session.cycle(backwards:false)
    precondition(key(3.3) == nil && key(3.4,shift:true) == -1 && key(3.5) == nil)
    session.stop()
    precondition(key(3.6) == nil)

    // A terminal can report a pinned scrollbar at either end, while the
    // foreground program still consumes both wheel directions.
    var nested = main
    nested.nested = true
    for sign: Int32 in [-1,1] {
        let bar = ScrollTarget.Bar(element:main.element!,value:sign > 0 ? 0 : 1,low:0,high:1)
        guard case .ready = main.state(for:sign,bar:bar),
              case .paused = nested.state(for:sign,bar:bar),
              case .ready = nested.state(for:-sign,bar:bar) else { preconditionFailure() }
        let jump = ScrollSession.wheel(sign * 300_000,at:main.point)!
        precondition(NSEvent(cgEvent:jump)?.scrollingDeltaY == CGFloat(sign) * 300_000)
    }
    let wheel = ScrollSession.wheel(-60,at:main.point)!
    precondition(wheel.location == main.point && wheel.flags.isEmpty)
    precondition(wheel.getIntegerValueField(.eventSourceUserData) == ScrollSession.marker)
    let event = NSEvent(cgEvent:wheel)!
    precondition(event.hasPreciseScrollingDeltas && event.scrollingDeltaY == -60)
    print("Scroll direction, key release, speed, pane selection and wheel coordinates OK")
}

private func checkThreadPane() {
    let card = AXUIElementCreateApplication(741000)
    let list = AXUIElementCreateApplication(741001)
    let pane = AXUIElementCreateApplication(741002)
    let thread = CGRect(x:1271,y:158,width:646,height:919)
    for box in [CGRect(x:1271,y:767,width:646,height:127), CGRect(x:1325,y:247,width:570,height:378)] {
        let point = CGPoint(x:box.midX,y:box.midY)
        func resolve(_ names: [AXUIElement:[String]], slack: Bool = true) -> CGRect? {
            ScrollTarget.webPane(in:[card,list,pane],at:point,slack:slack,classes:{ names[$0] ?? [] },
                                 bounds:{ $0 == card ? box : thread },
                                 overflow:{ $0 == card ? box : nil })?.frame
        }
        precondition(resolve([:]) == box)
        precondition(resolve([pane:["c-scrollbar__hider"]],slack:false) == box)
        precondition(resolve([list:["c-virtual_list__scroll_container"],pane:["c-scrollbar__hider"]]) == thread)
        precondition(resolve([pane:["c-scrollbar__hider"]]) == thread)
        precondition(resolve([list:["c-virtual_list__scroll_container"]]) == thread)
    }
}

private func checkFileTreePane() {
    let folder = AXUIElementCreateApplication(742000)
    let tree = AXUIElementCreateApplication(742001)
    let pane = AXUIElementCreateApplication(742002)
    let viewport = CGRect(x:270,y:147,width:298,height:929)
    let outline = CGRect(x:270,y:147,width:283,height:929)
    let branch = CGRect(x:270,y:372,width:267,height:704)
    let window = CGRect(x:0,y:0,width:1920,height:1080)
    let page = CGRect(x:237,y:35,width:1679,height:1041)
    let probes = ScrollTarget.webEdgeProbes(in:page,window:window)
    guard let point = probes.first(where:viewport.contains) else { preconditionFailure() }
    func resolve(lastRow: CGRect, clippedFolder: Bool) -> CGRect? {
        ScrollTarget.webPane(in:[folder,tree,pane],at:point,outline:tree,slack:false,classes:{ _ in [] },
                             bounds:{ $0 == pane ? viewport : outline }) { node in
            if node == folder && clippedFolder { return branch }
            if node == tree && ScrollTarget.overflows(lastRow,in:outline) { return outline }
            return nil
        }?.frame
    }
    let hidden = CGRect(x:270,y:1076,width:267,height:0)
    precondition(resolve(lastRow:hidden,clippedFolder:false) == viewport)
    precondition(resolve(lastRow:hidden,clippedFolder:true) == viewport)
    precondition(resolve(lastRow:branch,clippedFolder:false) == nil)
}
