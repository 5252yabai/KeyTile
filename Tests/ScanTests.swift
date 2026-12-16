import AppKit

// Synthetic AX handles are used only as opaque identities. No AX queries,
// event posting, NSApplication, panel or screen capture are needed here.
private struct Fixture {
    let root = AXUIElementCreateApplication(700000)
    let sidebar = AXUIElementCreateApplication(700001)
    let toolbar = AXUIElementCreateApplication(700002)
    let buttons = (0..<138).map { AXUIElementCreateApplication(pid_t(700010+$0)) }
    var splitTools = false

    var scope: HintScope {
        HintScope(pid:700000,screen:CGRect(x:-1200,y:100,width:1200,height:800),window:root)
    }

    func inspect(_ e: AXUIElement, _ area: AXUIElement?, _ tree: inout HintTree) -> Hint? {
        if CFEqual(e,root) {
            if splitTools {
                tree.append(buttons,in:root)
            } else {
                tree.append([sidebar,toolbar],in:root)
            }
        } else if CFEqual(e,sidebar) {
            tree.append(Array(buttons.prefix(130)),in:area)
        } else if CFEqual(e,toolbar) {
            // Repeated child and a cycle cannot duplicate work.
            tree.append(Array(buttons.suffix(8))+[buttons[130],root],in:area)
        } else {
            precondition(area == root)
            let i = buttons.firstIndex(of:e)!
            let rect: CGRect
            if i < 130 {
                rect = CGRect(x:10+i%10*30,y:10+i/10*30,width:22,height:20)
            } else if splitTools && i >= 134 {
                rect = CGRect(x:1100,y:50+(i-134)*40,width:22,height:20)
            } else {
                rect = CGRect(x:(splitTools ? 10:810)+(i-130)*40,y:740,width:22,height:20)
            }
            return Hint(element:e,frame:rect,title:i < 130 ? "Left" : "Tool",webRole:"AXButton",webArea:area)
        }
        return nil
    }
}

@MainActor
func checkScan() async {
    checkShortcuts()
    checkScrolling()
    checkTextLinks()
    let fixture = Fixture()
    let canvas = Canvas()
    canvas.grid = Grid(bounds:CGRect(origin:.zero,size:fixture.scope.screen.size))
    let clock = ContinuousClock()
    let start = clock.now
    var began = [AXUIElement:ContinuousClock.Instant]()
    var original = [Hint.Identity:String]()
    var first: Duration?
    var updates = 0
    var previous = 0
    let result = await Hint.collect(fixture.scope,inspect:fixture.inspect,probe:{ hint in
        if hint.title == "Tool" { return .match }
        if began[hint.element] == nil { began[hint.element] = clock.now }
        else { precondition(began.count == 130, "Retried before checking the other controls") }
        return clock.now-began[hint.element]! >= .milliseconds(10) ? .match : .miss
    },isCurrent:{ true }) { batch in
        let elapsed = clock.now-start
        precondition(batch.count > previous)
        previous = batch.count
        updates += 1
        canvas.present(batch,in:fixture.scope,preview:true)
        if first == nil {
            first = elapsed
            precondition(batch.count < 130 && elapsed < .milliseconds(1200))
            precondition(canvas.choices.filter { $0.1.title == "Tool" }.count == 8)
            for (key,hint) in canvas.choices {
                precondition(key.count == 2)
                original[hint.identity] = key
            }
            canvas.prefix = "A"
        } else {
            precondition(canvas.prefix == "A" && !canvas.choices.isEmpty)
            canvas.prefix = ""
            for (key,hint) in canvas.choices {
                if let old = original[hint.identity] { precondition(key == old) }
                original[hint.identity] = key
            }
            canvas.prefix = "A"
        }
    }
    let end = clock.now-start
    precondition(result?.count == 138 && began.count == 130 && updates >= 1)
    canvas.present(result!,in:fixture.scope)
    precondition(canvas.prefix == "A")
    canvas.prefix = ""
    precondition(Set(canvas.choices.map { $0.0 }).count == 138)
    precondition(Set(canvas.choices.map { $0.1.element }) == Set(fixture.buttons))
    precondition(canvas.choices.allSatisfy { original[$0.1.identity] == nil || original[$0.1.identity] == $0.0 })
    print("First preview \(first!) with 8/8 tools, final \(end) with 138/138, \(updates) previews")

    // The tools live in different quadrants, with the bottom group in a long list.
    let split = Fixture(splitTools:true)
    let splitCanvas = Canvas()
    splitCanvas.grid = canvas.grid
    var toolKeys = [Hint.Identity:String]()
    var samples = 0
    var seen = Set<AXUIElement>()
    let mixed = await Hint.collect(split.scope,inspect:split.inspect,probe:{ hint in
        if hint.title == "Tool" { return .match }
        if seen.insert(hint.element).inserted { return .miss }
        if samples == 1 && hint.element == split.buttons[0] { usleep(40_000) }
        return .match
    },isCurrent:{ true }) { batch in
        samples += 1
        splitCanvas.present(batch,in:split.scope,preview:true)
        for (key,hint) in splitCanvas.choices where hint.title == "Tool" {
            if let old = toolKeys[hint.identity] { precondition(old == key) }
            toolKeys[hint.identity] = key
        }
        precondition(toolKeys.count == 8)
    }
    precondition(samples > 1 && mixed?.count == 138)
    splitCanvas.present(mixed!,in:split.scope)
    let tools = splitCanvas.choices.filter { $0.1.title == "Tool" }
    precondition(tools.count == 8 && tools.allSatisfy { toolKeys[$0.1.identity] == $0.0 })
    precondition(tools.contains { $0.1.center.x > 1000 && $0.1.center.y < 400 })
    precondition(tools.contains { $0.1.center.x < 600 && $0.1.center.y > 700 })
    print("Bottom and right tools keep their labels OK")

    // A renderer may only resolve the last queried position. Require a
    // consecutive pair, and make sure other regions get a turn first.
    var last: AXUIElement?
    var tries = [AXUIElement:Int]()
    var order = [AXUIElement]()
    let sticky = await Hint.collect(split.scope,inspect:split.inspect,probe:{ hint in
        defer { last = hint.element }
        tries[hint.element,default:0] += 1
        if tries[hint.element] == 2 { order.append(hint.element) }
        return last == hint.element ? .match : .miss
    },isCurrent:{ true }) { _ in }
    precondition(sticky?.count == 138 && tries.values.allSatisfy { $0 <= 4 })
    precondition(order.prefix(4).contains { split.buttons.suffix(8).contains($0) })

    // Exercise the 32 ms preview and the 1.2 s checkpoint independently of
    // retry throughput. Do not assume a slow scan just because many hits miss.
    var checked = 0
    var sizes = [Int]()
    let slow = await Hint.collect(fixture.scope,inspect:fixture.inspect,probe:{ _ in
        checked += 1
        if checked == 5 { usleep(40_000) }
        if checked == 35 { usleep(1_210_000) }
        return .match
    },isCurrent:{ true }) { batch in
        sizes.append(batch.count)
    }
    precondition(sizes.first == 5 && sizes.contains(35) && slow?.count == 138)
    print("Early small batch, delayed preview and consecutive web probes OK")

    var attempts = [AXUIElement:Int]()
    let limited = await Hint.collect(fixture.scope,inspect:fixture.inspect,probe:{ hint in
        attempts[hint.element,default:0] += 1
        return hint.element == fixture.buttons[0] ? .miss : .child
    },isCurrent:{ true }) { _ in preconditionFailure("Published unverified control") }
    precondition(limited?.isEmpty == true && attempts.count == 138 && attempts[fixture.buttons[0]] == 5)
    precondition(attempts.values.reduce(0,+) == 142)

    var current = true
    var count = 0
    let stale = await Hint.collect(fixture.scope,inspect:fixture.inspect,probe:{ _ in .match },
                                   isCurrent:{ current }) { _ in
        count += 1
        current = false
    }
    precondition(stale == nil && count == 1)
    let stopped = Task {
        await Hint.collect(fixture.scope,inspect:fixture.inspect,probe:{ _ in .match },isCurrent:{ true }) { _ in
            count += 1
            withUnsafeCurrentTask { $0?.cancel() }
        }
    }
    let cancelled = await stopped.value
    precondition(cancelled == nil && count == 2)
    print("Bounded retries, duplicate children, window change and cancellation OK")
    await checkWebPreview()
    await checkVisibleWebGroups()
    checkLongPage()
    checkTabBarLookup()
    checkBadges()
    await checkRows()
    checkHintLabels()
    checkZoomPage()
}

@MainActor
private func checkWebPreview() async {
    let fixture = Fixture()
    let web = fixture.buttons[0]
    let covered = fixture.buttons[1]
    let late = fixture.buttons[2]
    let menu = fixture.toolbar
    let priority = Hint.WebPreview(area:fixture.root,controls:[web,covered,late])
    nonisolated func inspect(_ element: AXUIElement, _ area: AXUIElement?, _ tree: inout HintTree) -> Hint? {
        if element == fixture.root {
            tree.append([menu],in:nil)
            tree.append(fixture.buttons,in:fixture.root)
            return nil
        }
        if element == menu {
            return Hint(element:menu,frame:CGRect(x:0,y:0,width:20,height:20),title:"Toolbar")
        }
        return fixture.inspect(element,area,&tree)
    }
    var probes = [AXUIElement:Int]()
    var previews = [[AXUIElement]]()
    let result = await Hint.collect(fixture.scope,priority:priority,inspect:inspect,probe:{ hint in
        let e = hint.element
        probes[e,default:0] += 1
        if e == covered || (e == late && probes[e]! <= 3) { return .miss }
        if e == web && probes[e] == 1 { return .miss }
        return .match
    },isCurrent:{ true }) { hints in
        let ids = hints.map(\.element)
        precondition(!ids.contains(covered) && Set(ids).count == ids.count)
        previews.append(ids)
    }
    precondition(previews.first == [web] && previews.dropFirst().first?.contains(menu) == true)
    let expected = Set(fixture.buttons + [menu]).subtracting([covered])
    precondition(result?.count == expected.count && Set(result!.map(\.element)) == expected)
    let stale = await Hint.collect(fixture.scope,priority:priority,inspect:inspect,probe:{ _ in .match },
                                   isCurrent:{ false }) { _ in preconditionFailure("Stale web preview") }
    precondition(stale == nil)
    print("Web preview, toolbar, covered control and full scan fallback OK")
}

@MainActor
private func checkVisibleWebGroups() async {
    let f = Fixture()
    let visible = Array(f.buttons[55...58])
    var visited = [AXUIElement]()
    var firstBatch: [AXUIElement]?
    let result = await Hint.collect(f.scope, isolation:MainActor.shared, inspect:{ e, area, tree in
        if e == f.root {
            tree.prioritize([f.sidebar] + visible, in:e)
        }
        return f.inspect(e,area,&tree)
    },probe:{ hint in
        visited.append(hint.element)
        return .match
    },isCurrent:{ true }) { hints in
        if firstBatch == nil { firstBatch = hints.map(\.element) }
    }
    precondition(firstBatch == visible, "Show verified links before scanning the rest of the page")
    precondition(visited.prefix(4).elementsEqual([visible[0],visible[3],visible[1],visible[2]]))
    precondition(visited.count == f.buttons.count && Set(result!.map(\.element)) == Set(f.buttons))
    print("Visible groups, immediate preview and missing search results OK")
}

private func checkLongPage() {
    let viewport = CGRect(x:-1200,y:100,width:1200,height:800)
    let row = CGRect(x:-1000,y:250,width:120,height:24)
    let below = CGRect(x:-1000,y:900,width:120,height:0)
    let above = CGRect(x:-1000,y:100,width:120,height:1)
    func useSearch(_ frames: [CGRect]) -> Bool {
        Hint.hasClippedRows(count:frames.count,viewport:viewport) { frames[$0] }
    }
    var rows = Array(repeating:row,count:80)
    precondition(!useSearch(rows))
    rows[79] = below
    precondition(!useSearch(rows), "A single clipped footer does not make a long page")
    rows[60...] = ArraySlice(repeating:below,count:20)
    precondition(useSearch(rows))
    rows = Array(repeating:above,count:25) + Array(repeating:row,count:55)
    precondition(useSearch(rows))
    precondition(!useSearch(Array(rows.prefix(8))))
    precondition(!Hint.hasClippedRows(count:100,viewport:viewport) { _ in nil })
}

private func checkTabBarLookup() {
    let f = Fixture()
    let group = f.sidebar, strip = f.root, tabList = f.toolbar, bar = f.buttons[4]
    var cache = Hint.TabBarLookup()
    var parts: [AXUIElement]?
    var reads = 0
    func lookup(_ group: AXUIElement) -> AXUIElement? {
        cache.container(for:group, parent:{ $0 == strip ? bar : strip }, children:{ _ in
            reads += 1
            return parts
        },role:{ $0 == tabList ? kAXTabGroupRole : kAXGroupRole })
    }
    precondition(lookup(group) == nil)
    parts = [tabList,group]
    precondition(lookup(group) == bar && lookup(group) == bar && reads == 2)
    for _ in 0..<138 { precondition(lookup(f.buttons[5]) == nil) }
    precondition(reads == 3)
    cache = Hint.TabBarLookup()
    parts = [group]
    precondition(lookup(group) == nil && reads == 4)
    print("Per-scan new-tab detection, ordinary siblings and transient AX failure OK")
}
