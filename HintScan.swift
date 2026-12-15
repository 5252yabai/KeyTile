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
        var fromEnd = false
    }
    private var groups: ArraySlice<Group> = []
    private var visited = Set<AXUIElement>()

    mutating func append(_ children: [AXUIElement], in area: AXUIElement?) {
        if !children.isEmpty { groups.append(Group(children:children[...],area:area)) }
    }

    mutating func next() -> (AXUIElement,AXUIElement?)? {
        while var group = groups.popFirst() {
            let element = group.fromEnd ? group.children.removeLast() : group.children.removeFirst()
            if !group.children.isEmpty {
                group.fromEnd.toggle()
                groups.append(group)
            }
            if visited.insert(element).inserted { return (element,group.area) }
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
               !shown.isEmpty || found.count > alphabet.count ||
               (discovered > alphabet.count && now >= start + .milliseconds(80)) || timed {
                // A row can still be superseded by a nested link.
                let batch = unique(found[checkedCount...].filter { $0.webRole != "AXRow" },keeping:shown)
                checkedCount = found.count
                nextUpdate = now + .milliseconds(60)
                if batch.count > shown.count {
                    guard !Task.isCancelled, timed || isCurrent() else { return nil }
                    shown = batch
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
                    retry = (hint,WebRetry(start:clock.now))
                }
                continue
            }
            if let (element,area) = tree.next() {
                if let hint = inspect(element,area,&tree) {
                    pending.append(hint)
                    discovered += 1
                }
            } else if let retry {
                try? await clock.sleep(until:retry.schedule.due)
            } else {
                guard !Task.isCancelled, isCurrent() else { return nil }
                return unique(found,keeping:shown)
            }
        }
        return nil
    }
}
