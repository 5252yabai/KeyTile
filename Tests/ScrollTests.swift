import AppKit

@MainActor
func checkScrolling() {
    var motion = ScrollMotion()
    func key(_ code: UInt16, repeatKey: Bool = false, fast: Bool = false) -> Int32? {
        motion.press(code,repeated:repeatKey,fast:fast,height:480)
    }
    precondition(key(38,repeatKey:true) == nil && !motion.repeating)
    precondition(key(38) == -60 && motion.tick(elapsed:0.02,fast:false) == 0)
    precondition(key(38,repeatKey:true) == nil && motion.repeating)
    precondition(motion.tick(elapsed:0.02,fast:false) == -12)
    precondition(motion.tick(elapsed:0.02,fast:true) == -24)
    precondition(motion.tick(elapsed:2,fast:false) == -24)
    precondition(key(40,fast:true) == 120 && !motion.repeating)
    motion.release(38)
    precondition(motion.held == 40)
    motion.release(40)
    precondition(motion.held == nil)
    precondition(key(125) == -60 && key(126) == 60)
    precondition(key(2) == -240 && key(32) == 240 && motion.held == nil)
    precondition(motion.press(2,repeated:false,fast:false,height:nil) == nil)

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
    _ = session.motion.press(38,repeated:false,fast:false,height:nil)
    session.cycle(backwards:true)
    precondition(session.motion.held == nil && session.index == 2)
    session.cycle(backwards:false)
    precondition(session.selected?.element == main.element)
    let wheel = ScrollSession.wheel(-60,at:main.point)!
    precondition(wheel.location == main.point && wheel.flags.isEmpty)
    precondition(wheel.getIntegerValueField(.eventSourceUserData) == ScrollSession.marker)
    let event = NSEvent(cgEvent:wheel)!
    precondition(event.hasPreciseScrollingDeltas && event.scrollingDeltaY == -60)
    print("Scroll direction, key release, speed, pane selection and wheel coordinates OK")
}
