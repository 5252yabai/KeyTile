import AppKit

struct HintScan {
    let hints: [Hint]
    let pages: [AXUIElement:ZoomPage]
}

// Give sibling groups turns. A long sidebar must not hide the rest of the window.
// Within a group, start at both ends so the last toolbar is reached early too.
struct HintTree {
    private struct Group {
        var children: ArraySlice<AXUIElement>
        let area: AXUIElement?
        let row: AXUIElement?
        var fromEnd = false
    }
    private var groups: ArraySlice<Group> = []
    private var deferred: ArraySlice<Group> = []
    private var visible: (area:AXUIElement, elements:Set<AXUIElement>)?
    private var visited = Set<AXUIElement>()
    private(set) var row: AXUIElement?

    // Search results are an ordering hint only. Keep the original tree edges
    // for row ownership, and visit even the children the renderer omitted.
    mutating func prioritize(_ elements: [AXUIElement], in area: AXUIElement) {
        visible = (area,Set(elements))
    }

    mutating func resumeDeferred() -> Bool {
        guard groups.isEmpty, !deferred.isEmpty else { return false }
        visible = nil
        groups = deferred
        deferred = []
        return true
    }

    mutating func append(_ children: [AXUIElement], in area: AXUIElement?, row: AXUIElement? = nil) {
        guard !children.isEmpty else { return }
        guard let visible, area == visible.area else {
            groups.append(Group(children:children[...],area:area,row:row))
            return
        }
        var first = [AXUIElement](), later = [AXUIElement]()
        for child in children {
            if visible.elements.contains(child) { first.append(child) }
            else { later.append(child) }
        }
        if !first.isEmpty { groups.append(Group(children:first[...],area:area,row:row)) }
        if !later.isEmpty { deferred.append(Group(children:later[...],area:area,row:row)) }
    }

    mutating func next() -> (AXUIElement,AXUIElement?)? {
        while var group = groups.popFirst() {
            let element = group.fromEnd ? group.children.removeLast() : group.children.removeFirst()
            if !group.children.isEmpty {
                group.fromEnd.toggle()
                groups.append(group)
            }
            if visited.insert(element).inserted {
                row = group.row
                return (element,group.area)
            }
        }
        return nil
    }
}

// Keep slow web controls in one corner from delaying retries elsewhere.
private struct PendingHits {
    let middle: CGPoint
    private var regions = [ArraySlice<(hint:Hint, due:ContinuousClock.Instant)>](repeating:[],count:4)
    private var cursor = 0
    private var burst = 0

    init(_ screen: CGRect) {
        middle = CGPoint(x:screen.width/2,y:screen.height/2)
    }

    mutating func append(_ hint: Hint, due: ContinuousClock.Instant) {
        let point = hint.center
        let region = (point.x >= middle.x ? 1 : 0) + (point.y >= middle.y ? 2 : 0)
        regions[region].append((hint,due))
    }

    private mutating func rotate() {
        cursor = (cursor+1) % regions.count
        burst = 0
    }

    var isEmpty: Bool { regions.allSatisfy { $0.isEmpty } }

    mutating func next() -> (hint:Hint, due:ContinuousClock.Instant)? {
        for _ in regions.indices {
            if let hint = regions[cursor].popFirst() {
                burst += 1
                return hint
            }
            rotate()
        }
        return nil
    }

    mutating func didProbe(_ hit: Hint.Hit) {
        if hit != .match || burst >= 8 { rotate() }
    }
}

extension Hint {
    struct WebPreview {
        let area: AXUIElement
        let controls: [AXUIElement]
        var viewport: CGRect? = nil
    }

    enum Hit { case match, child, miss }

    // Return nil on cancellation or a change of window/document, never a partial
    // result that the caller could mistake for the current window's final scan.
    static func collect(_ scope: HintScope, priority: WebPreview? = nil, isolation: isolated (any Actor)? = nil,
                        inspect: (AXUIElement,AXUIElement?,inout HintTree) -> Hint?,
                        probe: (Hint) -> Hit, isCurrent: () -> Bool,
                        preview: @MainActor ([Hint]) -> Void) async -> [Hint]? {
        var tree = HintTree()
        tree.append([scope.window],in:nil)
        var pending = PendingHits(scope.screen)
        var retry: (hint:Hint, schedule:WebRetry)?
        var wrappedRows = Set<AXUIElement>()
        var delayed: ArraySlice<(hint:Hint, due:ContinuousClock.Instant, last:Bool)> = []
        var retrying = false
        var found = [Hint]()
        var shown = [Hint]()
        var checkedCount = 0
        var candidates = priority?.controls[...] ?? []
        var early = [Hint]()
        var toolbarReady = false
        var flushVisible = false
        let clock = ContinuousClock()
        let start = clock.now
        var checkpoint = start + .milliseconds(1200)
        var nextUpdate = start
        while !Task.isCancelled {
            let now = clock.now
            let timed = now >= checkpoint
            if timed {
                guard isCurrent() else { return nil }
                checkpoint = now + .milliseconds(1200)
            }
            // A fast, small window can finish with one-key labels. Otherwise
            // publish confirmed controls without waiting for the whole tree.
            let ready = toolbarReady || retrying || !shown.isEmpty || found.count > alphabet.count ||
                now >= start + .milliseconds(32)
            let publish = flushVisible || (ready && now >= nextUpdate)
            flushVisible = false
            if found.count > checkedCount, publish {
                // A row can still be superseded by a nested link.
                let batch = unique(found[checkedCount...].filter { $0.webRole != "AXRow" },keeping:shown)
                checkedCount = found.count
                if batch.count > shown.count {
                    guard !Task.isCancelled, timed || isCurrent() else { return nil }
                    shown = batch
                    nextUpdate = now + .milliseconds(now < start + .milliseconds(180) ? 32 : 60)
                    await preview(early.isEmpty ? batch : unique(early,keeping:batch))
                    continue
                }
            }
            // The preview must not mark nodes visited or enqueue their descendants.
            // Yield to the toolbar after the first hit, even on a slow page.
            if let priority, !retrying, early.count < 10, now < start + .milliseconds(32),
               (early.isEmpty && now < start + .milliseconds(12)) || toolbarReady,
               let element = candidates.popFirst() {
                var scratch = HintTree()
                guard let hint = inspect(element,priority.area,&scratch),
                      let role = hint.webRole, role != "AXRow", !Task.isCancelled else { continue }
                var hit = probe(hint)
                if hit == .miss && !Task.isCancelled { hit = probe(hint) }
                if hit == .miss {
                    try? await clock.sleep(for:.microseconds(750))
                    guard !Task.isCancelled else { return nil }
                    hit = probe(hint)
                }
                if hit == .match {
                    early.append(hint)
                    if early.count == 1 || early.count == 10 || candidates.isEmpty || clock.now >= start + .milliseconds(32) {
                        guard !Task.isCancelled, isCurrent() else { return nil }
                        await preview(unique(early,keeping:shown))
                    }
                }
                continue
            }
            if let (element,area) = tree.next() {
                guard let hint = inspect(element,area,&tree), !Task.isCancelled else { continue }
                if hint.isPressGroup, let row = tree.row { wrappedRows.insert(row) }
                let verified = early.contains { $0.frame == hint.frame && $0.identity == hint.identity }
                if !verified { early.removeAll { $0.element == hint.element } }
                let hit = verified ? Hit.match : probe(hint)
                if hit == .match {
                    found.append(hint)
                    if priority != nil && !toolbarReady && hint.webArea == nil {
                        toolbarReady = true
                        nextUpdate = now
                    }
                }
                if hit == .miss, hint.retriesHit {
                    let due = clock.now + .microseconds(WebRetry.delay)
                    if hint.isPressGroup || hint.webRole == "AXRow" {
                        delayed.append((hint,due,false))
                    } else {
                        pending.append(hint,due:due)
                    }
                }
            } else if tree.resumeDeferred() {
                // Don't wait for the next timer tick while reading offscreen nodes.
                flushVisible = true
                continue
            } else if !retrying && (!delayed.isEmpty || !pending.isEmpty) {
                // Show responsive controls before waiting for retries.
                retrying = true
            } else if var waiting = retry {
                if now < waiting.schedule.due {
                    try? await clock.sleep(until:waiting.schedule.due)
                    continue
                }
                let hit = probe(waiting.hint)
                if hit == .match { found.append(waiting.hint) }
                retry = hit == .miss && waiting.schedule.retryAfterMiss() ? waiting : nil
            } else if let item = delayed.first, item.due <= now || pending.isEmpty {
                if wrappedRows.contains(item.hint.element) {
                    delayed.removeFirst()
                    continue
                }
                if now < item.due {
                    try? await clock.sleep(until:item.due)
                    continue
                }
                delayed.removeFirst()
                let hit = probe(item.hint)
                if hit == .match { found.append(item.hint) }
                if hit == .miss {
                    if !item.last {
                        delayed.append((item.hint,clock.now + .milliseconds(20),true))
                    } else if item.hint.isPressGroup {
                        // Some renderers only resolve the most recently queried point.
                        retry = (item.hint,WebRetry(groupStart:clock.now))
                    }
                }
            } else if let item = pending.next() {
                if now < item.due { try? await clock.sleep(until:item.due) }
                guard !Task.isCancelled else { return nil }
                let hit = probe(item.hint)
                pending.didProbe(hit)
                if hit == .match { found.append(item.hint) }
                // Only a persistent miss needs uninterrupted probes at this point.
                if hit == .miss { retry = (item.hint,WebRetry(start:clock.now)) }
            } else {
                guard !Task.isCancelled, isCurrent() else { return nil }
                return unique(found.filter { !wrappedRows.contains($0.element) },keeping:shown)
            }
        }
        return nil
    }
}
