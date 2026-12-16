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
    let fixture = Fixture()
    let canvas = Canvas()
    canvas.grid = Grid(bounds:CGRect(origin:.zero,size:fixture.scope.screen.size),columns:4)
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
            canvas.query = "tool"
            precondition(canvas.choices.count == 8)
            precondition(canvas.choices.allSatisfy { $0.1.title == "Tool" && original[$0.1.identity] == $0.0 })
            canvas.query = ""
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

    // Keep the search active through every preview and the final assignment.
    // The tools live in different quadrants, with the bottom group in a long list.
    let split = Fixture(splitTools:true)
    let filtered = Canvas()
    filtered.grid = canvas.grid
    filtered.query = "tool"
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
        filtered.present(batch,in:split.scope,preview:true)
        precondition(filtered.choices.allSatisfy { $0.1.title == "Tool" })
        for (key,hint) in filtered.choices {
            if let old = toolKeys[hint.identity] { precondition(old == key) }
            toolKeys[hint.identity] = key
        }
        precondition(toolKeys.count == 8)
    }
    precondition(samples > 1 && mixed?.count == 138)
    filtered.present(mixed!,in:split.scope)
    precondition(filtered.choices.count == 8 && filtered.choices.allSatisfy { toolKeys[$0.1.identity] == $0.0 })
    precondition(filtered.choices.contains { $0.1.center.x > 1000 && $0.1.center.y < 400 })
    precondition(filtered.choices.contains { $0.1.center.x < 600 && $0.1.center.y > 700 })
    print("Bottom and right tools with an active search OK")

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
    await checkRows()
    checkHintLabels()
    checkZoomPage()
}
