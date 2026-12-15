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
    private var visited = Set<AXUIElement>()
    private(set) var row: AXUIElement?

    mutating func append(_ children: [AXUIElement], in area: AXUIElement?, row: AXUIElement? = nil) {
        if !children.isEmpty { groups.append(Group(children:children[...],area:area,row:row)) }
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

// AX hit tests can report the result of the previous point. Keep a retry on
// its point, but use the wait to discover candidates in other screen regions.
private struct PendingHits {
    let middle: CGPoint
    private var regions = [ArraySlice<Hint>](repeating:[],count:4)
    private var cursor = 0
    private var burst = 0

    init(_ screen: CGRect) {
        middle = CGPoint(x:screen.width/2,y:screen.height/2)
    }

    mutating func append(_ hint: Hint) {
        let point = hint.center
        let region = (point.x >= middle.x ? 1 : 0) + (point.y >= middle.y ? 2 : 0)
        regions[region].append(hint)
    }

    private mutating func rotate() {
        cursor = (cursor+1) % regions.count
        burst = 0
    }

    // Drain a short run of responsive controls, but yield the region on a miss.
    mutating func next() -> Hint? {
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
    enum Hit { case match, child, miss }

    // Return nil on cancellation or a change of window/document, never a partial
    // result that the caller could mistake for the current window's final scan.
    static func collect(_ scope: HintScope,
                        inspect: (AXUIElement,AXUIElement?,inout HintTree) -> Hint?,
                        probe: (Hint) -> Hit, isCurrent: () -> Bool,
                        preview: @MainActor ([Hint]) -> Void) async -> [Hint]? {
        var tree = HintTree()
        tree.append([scope.window],in:nil)
        var pending = PendingHits(scope.screen)
        var retry: (hint:Hint, schedule:WebRetry)?
        var wrappedRows = Set<AXUIElement>()
        var delayed: ArraySlice<(hint:Hint, due:ContinuousClock.Instant, last:Bool)> = []
        var resolvingRows = false
        var found = [Hint]()
        var shown = [Hint]()
        var checkedCount = 0
        var discovered = 0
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
            // Normally wait until key length is known. Slow scans may show a
            // smaller first batch with two-key codes reserved for later arrivals.
            if found.count > checkedCount, now >= nextUpdate,
               resolvingRows || !shown.isEmpty || found.count > alphabet.count ||
               (discovered > alphabet.count && now >= start + .milliseconds(80)) || timed {
                // A row can still be superseded by a nested link.
                let batch = unique(found[checkedCount...].filter { $0.webRole != "AXRow" },keeping:shown)
                checkedCount = found.count
                if batch.count > shown.count {
                    guard !Task.isCancelled, timed || isCurrent() else { return nil }
                    shown = batch
                    nextUpdate = now + .milliseconds(60)
                    await preview(batch)
                    continue
                }
            }
            if var waiting = retry, now >= waiting.schedule.due {
                let hit = probe(waiting.hint)
                if hit == .match { found.append(waiting.hint) }
                retry = hit == .miss && waiting.schedule.retryAfterMiss() ? waiting : nil
                continue
            }
            if retry == nil, let hint = pending.next() {
                let hit = probe(hint)
                pending.didProbe(hit)
                if hit == .match { found.append(hint) }
                if hit == .miss, hint.retriesHit {
                    if hint.isPressGroup || hint.webRole == "AXRow" {
                        // An outline may initially answer for every channel. Let the
                        // other controls through before revisiting those points.
                        delayed.append((hint,clock.now + .milliseconds(10),false))
                    } else {
                        retry = (hint,WebRetry(start:clock.now))
                    }
                }
                continue
            }
            if let (element,area) = tree.next() {
                if let hint = inspect(element,area,&tree) {
                    if hint.isPressGroup, let row = tree.row { wrappedRows.insert(row) }
                    pending.append(hint)
                    discovered += 1
                }
            } else if let retry {
                try? await clock.sleep(until:retry.schedule.due)
            } else if let item = delayed.first {
                if !resolvingRows {
                    // Publish even a small menu before waiting on the outline.
                    resolvingRows = true
                    continue
                }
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
            } else {
                guard !Task.isCancelled, isCurrent() else { return nil }
                return unique(found.filter { !wrappedRows.contains($0.element) },keeping:shown)
            }
        }
        return nil
    }
}
