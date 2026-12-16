import AppKit

private struct Outline {
    let root = AXUIElementCreateApplication(720000)
    let menu = AXUIElementCreateApplication(720001)
    let text = AXUIElementCreateApplication(720002)
    let overlay = AXUIElementCreateApplication(720003)
    let rows = (0..<31).map { AXUIElementCreateApplication(pid_t(721000+$0)) }
    let groups = (0..<31).map { AXUIElementCreateApplication(pid_t(722000+$0)) }

    var scope: HintScope {
        HintScope(pid:720000,screen:CGRect(x:0,y:0,width:900,height:800),window:root)
    }

    func inspect(_ e: AXUIElement, _ area: AXUIElement?, _ tree: inout HintTree) -> Hint? {
        if e == root {
            tree.append(rows+[menu],in:root)
            return nil
        }
        if e == menu {
            return Hint(element:e,frame:CGRect(x:500,y:10,width:80,height:24),title:"Menu")
        }
        if let i = rows.firstIndex(of:e) {
            tree.append([groups[i],groups[i]],in:area,row:e)
            return Hint(element:e,frame:CGRect(x:0,y:i*24,width:240,height:22),title:"Row",webRole:"AXRow")
        }
        let i = groups.firstIndex(of:e)!
        precondition(tree.row == rows[i])
        // A padded wrapper has a slightly different center from its action.
        return Hint(element:e,frame:CGRect(x:24,y:i*24,width:208,height:22),title:"Channel",isPressGroup:true)
    }

    func hit(_ hint: Hint, _ node: AXUIElement?) -> Hint.Hit {
        hint.classifyHit(node,role:{ e in
            if e == root { return kAXOutlineRole }
            if e == text { return kAXStaticTextRole }
            if e == overlay { return kAXButtonRole }
            return kAXGroupRole
        },parent:{ $0 == root ? nil : hint.element },press:{ groups.contains($0) })
    }
}

@MainActor
func checkRows() async {
    let list = Outline()
    var tree = [Hint]()
    for i in 0..<23 {
        let row = CGRect(x:253,y:283+i*32,width:288,height:33)
        tree.append(Hint(element:list.rows[i],frame:row,title:"File",webRole:"AXRow"))
        if [0,1,2,5,6,11].contains(i) {
            let arrow = CGRect(x:i == 6 ? 261 : 253,y:283+i*32,width:16,height:33)
            tree.append(Hint(element:list.groups[i],frame:arrow,title:"Expand",isPressGroup:true))
        }
    }
    for items in [tree,Array(tree.reversed())] {
        let layout = HintLayout(items,bounds:CGRect(x:0,y:0,width:1920,height:1080),
                                guideSize:CGSize(width:300,height:26),search:.null,twoKeys:true)
        for (i,box) in layout.badges.enumerated() {
            let frame = items[i].frame
            precondition(box.minY == frame.minY && frame.contains(CGPoint(x:box.midX,y:box.midY)))
            precondition(!items[i].isPressGroup || box.minX == frame.minX)
            precondition(!layout.badges.prefix(i).contains { $0.intersects(box) })
        }
    }
    print("Expanded file tree keeps disclosure and file badges on their own rows")
    let clock = ContinuousClock()
    let expected = Set(list.groups+[list.menu])
    for run in 0..<4 {
        let start = clock.now
        var began = [AXUIElement:ContinuousClock.Instant]()
        var first: Duration?
        var last: AXUIElement?
        var attempts = [AXUIElement:Int]()
        let result = await Hint.collect(list.scope,inspect:list.inspect,probe:{ hint in
            if !hint.isPressGroup { return .match }
            let e = hint.element
            let i = list.groups.firstIndex(of:e)!
            attempts[e,default:0] += 1
            if began[e] == nil { began[e] = clock.now }
            defer { last = e }
            let delay = [0,18,i%2 == 0 ? 10 : 21,0][run]
            if run == 3 ? last != e : clock.now-began[e]! < .milliseconds(delay) {
                return list.hit(hint,list.root)
            }
            return list.hit(hint,i%2 == 0 ? e : list.text)
        },isCurrent:{ true }) { batch in
            precondition(batch.allSatisfy { expected.contains($0.element) })
            if first == nil {
                first = clock.now-start
                if run != 0 {
                    precondition(batch.map(\.element) == [list.menu])
                    precondition(attempts.values.allSatisfy { $0 == 1 })
                }
            }
        }
        precondition(result?.count == 32 && Set(result!.map(\.element)) == expected)
        precondition(first != nil && attempts.values.allSatisfy { $0 <= 4 })
        print("Outline run \(run): menu \(first!), 31/31 unique groups \(clock.now-start)")
    }

    let blocked = list.groups[9]
    let late = list.groups[10]
    var blockedChecks = 0
    var lateChecks = 0
    let visible = await Hint.collect(list.scope,inspect:list.inspect,probe:{ hint in
        if hint.element == blocked {
            blockedChecks += 1
            return list.hit(hint,list.overlay)
        }
        if hint.element == late {
            lateChecks += 1
            if lateChecks < 5 { return .miss }
        }
        return .match
    },isCurrent:{ true }) { batch in
        precondition(!batch.contains { $0.element == blocked || $0.webRole == "AXRow" })
    }
    precondition(blockedChecks == 6 && lateChecks == 5)
    precondition(visible?.count == 31 && Set(visible!.map(\.element)) == expected.subtracting([blocked]))
    let stopped = Task {
        await Hint.collect(list.scope,inspect:list.inspect,probe:{ hint in
            hint.isPressGroup ? .miss : .match
        },isCurrent:{ true }) { batch in
            precondition(batch.map(\.element) == [list.menu])
            withUnsafeCurrentTask { $0?.cancel() }
        }
    }
    let cancelled = await stopped.value
    precondition(cancelled == nil)

    let hint = visible!.first { $0.isPressGroup }!
    precondition(list.hit(hint,list.groups[9]) == .child)
    precondition(list.hit(hint,nil) == .miss)
    precondition(hint.classifyHit(list.text,role:{ _ in kAXStaticTextRole },
                                  parent:{ _ in hint.element },press:{ _ in nil }) == .miss)

    var calls = 0
    func select(_ hits: [AXUIElement], enabled: Bool = true, moved: Bool = false,
                switchWindow: Bool = false, success: Bool = true, right: Bool = false,
                move: Bool = false) -> Hint.Selection {
        var current = true
        var index = 0
        return hint.select(moveOnly:move,right:right,double:false,current:{ current },valid:{
            let found = hint.reachable {
                defer { index += 1 }
                return list.hit(hint,hits[min(index,hits.count-1)])
            }
            current = !switchWindow
            return found && hint.matchesGroup(at:hint.center,bounds:hint.frame.offsetBy(dx:moved ? 1 : 0,dy:0),
                                              enabled:enabled,role:kAXGroupRole,press:true)
        },press:{ element in
            precondition(element == hint.element)
            calls += 1
            return success
        })
    }
    precondition(select([list.overlay]) == .invalid)
    precondition(select([list.root]) == .invalid)
    precondition(select([list.text],enabled:false) == .invalid)
    precondition(select([list.text],moved:true) == .invalid)
    precondition(select([list.root,hint.element],switchWindow:true) == .invalid)
    precondition(select([list.text],right:true) == .pointer)
    precondition(select([list.text],move:true) == .pointer)
    precondition(calls == 0)
    precondition(select([list.root,list.root,list.text]) == .pressed && calls == 1)
    precondition(select([hint.element],success:false) == .failed && calls == 2)
    print("Covered row, stale position, disabled group, window switch, single press and pointer paths OK")
}
