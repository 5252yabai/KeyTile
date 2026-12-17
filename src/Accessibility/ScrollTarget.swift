import AppKit

// Frames and points stay in global Quartz coordinates until the overlay draws them.
struct ScrollTarget {
    let scope: HintScope
    let focus: AXUIElement?
    let element: AXUIElement?
    let frame: CGRect
    let point: CGPoint
    let windowBounds: CGRect
    var nested = false
    var web = false
    var textArea: AXUIElement?

    // Only sample the length for a jump. Do not read or retain terminal text.
    func textLength() async -> Int? {
        guard !Task.isCancelled, let textArea else { return nil }
        return Hint.attribute(textArea,kAXNumberOfCharactersAttribute) as? Int
    }

    var manual: Bool { element == nil }

    private static func focused(_ pid: pid_t) -> AXUIElement? {
        Hint.related(AXUIElementCreateApplication(pid),kAXFocusedUIElementAttribute)
    }

    private static func hit(_ point: CGPoint, in scope: HintScope) -> AXUIElement? {
        var hit: AXUIElement?
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system,0.12)
        guard AXUIElementCopyElementAtPosition(system,Float(point.x),Float(point.y),&hit) == .success,
              let hit, hit == scope.window || Hint.related(hit,kAXWindowAttribute) == scope.window else { return nil }
        return hit
    }

    private static func ancestors(of start: AXUIElement, in window: AXUIElement) -> [AXUIElement] {
        var list = [AXUIElement]()
        var current: AXUIElement? = start
        while let node = current, node != window, list.count < 48, !Task.isCancelled {
            list.append(node)
            current = Hint.related(node,kAXParentAttribute)
        }
        return list
    }

    // Chromium exposes overflow panes as groups. Offscreen children can have
    // a zero-height frame pinned to the clipping edge. Read only the two ends.
    static func overflows(_ child: CGRect, in frame: CGRect) -> Bool {
        !child.isNull && (child.minY < frame.minY-1 || child.maxY > frame.maxY+1 ||
            (child.height == 0 && (abs(child.minY-frame.minY) < 1 || abs(child.minY-frame.maxY) < 1)))
    }

    private static func overflowPane(_ group: AXUIElement, inside clip: CGRect) -> CGRect? {
        guard let box = Hint.bounds(group), box.width >= 90, box.height >= 120,
              box.width < clip.width*0.95 || box.height < clip.height*0.90 else { return nil }
        var count = 0
        let key = kAXChildrenAttribute as CFString
        guard AXUIElementGetAttributeValueCount(group,key,&count) == .success, count > 0 else { return nil }
        for index in [count-1,0] {
            var children: CFArray?
            if AXUIElementCopyAttributeValues(group,key,index,1,&children) == .success,
               let child = (children as? [AXUIElement])?.first, let rect = Hint.bounds(child),
               overflows(rect,in:box) { return box.intersection(clip) }
        }
        return nil
    }

    static func find(in scope: HintScope, at manual: CGPoint?) async -> [ScrollTarget] {
        guard let bounds = Hint.bounds(scope.window) else { return [] }
        let visible = bounds.intersection(scope.screen)
        guard !visible.isEmpty else { return [] }
        let focus = focused(scope.pid)
        if let manual {
            guard visible.contains(manual), hit(manual,in:scope) != nil else { return [] }
            return [ScrollTarget(scope:scope,focus:focus,element:nil,frame:visible,point:manual,windowBounds:bounds)]
        }

        // Probe visible content rather than enumerating thousands of offscreen rows.
        // Keep a point that actually hit the pane, even when its centre is covered.
        let focusedPath = focus.map { ancestors(of:$0,in:scope.window) } ?? []
        var targets = [ScrollTarget]()
        var roles = [AXUIElement:String]()
        var webGroups = [AXUIElement:CGRect]()
        var probes = [CGPoint]()
        if let focus, let box = Hint.bounds(focus)?.intersection(visible), !box.isEmpty {
            probes.append(CGPoint(x:box.midX,y:box.midY))
        }
        for y: CGFloat in [0.5,0.78,0.28] {
            for x: CGFloat in [0.5,0.12,0.88,0.32,0.68] {
                probes.append(CGPoint(x:visible.minX+visible.width*x,y:visible.minY+visible.height*y))
            }
        }
        let deadline = ContinuousClock.now + .milliseconds(350)
        for point in probes {
            if Task.isCancelled || ContinuousClock.now >= deadline { break }
            guard let leaf = hit(point,in:scope) else { continue }
            let path = ancestors(of:leaf,in:scope.window)
            var fallback: AXUIElement?
            var area: AXUIElement?
            var clip = visible
            var scrollDepth = 0
            for node in path {
                let role = roles[node] ?? (Hint.attribute(node,kAXRoleAttribute) as? String ?? "")
                roles[node] = role
                if role == kAXScrollAreaRole || role == "AXWebArea" {
                    guard let rect = Hint.bounds(node), rect.contains(point) else { continue }
                    scrollDepth += 1
                    clip = clip.intersection(rect)
                    if area == nil { area = node }
                } else if fallback == nil && [kAXTextAreaRole,kAXListRole,kAXTableRole,kAXOutlineRole].contains(role) {
                    fallback = node
                }
            }
            let isWeb = area.map { roles[$0] == "AXWebArea" } ?? false
            if isWeb, let web = area {
                for group in path.prefix(while:{ $0 != web }) where roles[group] == kAXGroupRole {
                    let box = webGroups[group] ?? overflowPane(group,inside:clip) ?? .null
                    webGroups[group] = box
                    if box.contains(point) {
                        scrollDepth += 1
                        area = group
                        clip = box
                        break
                    }
                }
            }
            guard let node = area ?? fallback else { continue }
            if area == nil, let rect = Hint.bounds(node) { clip = clip.intersection(rect) }
            guard clip.width >= 70, clip.height >= 70, clip.contains(point) else { continue }
            let textArea = fallback.flatMap { roles[$0] == kAXTextAreaRole ? $0 : nil }
            let candidate = ScrollTarget(scope:scope,focus:focus,element:node,frame:clip,point:point,
                                         windowBounds:bounds,nested:scrollDepth > 1,web:isWeb,textArea:textArea)
            if let i = targets.firstIndex(where:{ $0.element == node || $0.frame == clip }) {
                if candidate.distance < targets[i].distance { targets[i] = candidate }
            } else {
                targets.append(candidate)
            }
        }
        return ordered(targets,focusedPath:focusedPath)
    }

    private var distance: CGFloat { hypot(point.x-frame.midX,point.y-frame.midY) }

    static func ordered(_ targets: [ScrollTarget], focusedPath: [AXUIElement]) -> [ScrollTarget] {
        var list = targets.sorted {
            if $0.frame.minX != $1.frame.minX { return $0.frame.minX < $1.frame.minX }
            return $0.frame.minY < $1.frame.minY
        }
        // Prefer the nearest focused pane, except for small message composers.
        let focused = focusedPath.lazy.compactMap { node in
            targets.first { $0.element == node && $0.frame.height >= 140 }
        }.first
        let largest = targets.max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
        if let first = focused ?? largest, let i = list.firstIndex(where:{ $0.element == first.element }) {
            list = Array(list[i...]) + Array(list[..<i])
        }
        return list
    }

    struct Bar {
        let element: AXUIElement
        let value: Double
        let low: Double
        let high: Double

        func end(for delta: Int32) -> Double { delta > 0 ? low : high }

        func move(_ delta: Int32, progress: Double) -> Bool {
            let end = end(for:delta)
            let next = progress == 1 ? end : value + (end-value)*progress
            let key = kAXValueAttribute as CFString
            return AXUIElementSetAttributeValue(element,key,NSNumber(value:next)) == .success
        }
    }

    enum State { case ready(Bar?), paused, invalid }

    func state(for delta: Int32, bar: Bar?) -> State {
        // Only stop scroll chaining to an enclosing pane. At the outermost
        // level a terminal can route the wheel to a TUI while its bar stays put.
        if nested, let bar, bar.value == bar.end(for:delta) { return .paused }
        return .ready(bar)
    }

    func state(for delta: Int32, jumping: Bool) async -> State {
        guard !Task.isCancelled, let window = Hint.focusedWindow(scope.pid),
              let bounds = Hint.bounds(window) else { return .paused }
        guard window == scope.window, bounds == windowBounds else { return .invalid }
        let document = Hint.document(window)
        let focused = Self.focused(scope.pid)
        if document == nil && scope.document != nil || focused == nil && focus != nil { return .paused }
        guard document == scope.document, focused == focus else { return .invalid }
        // Rows can disappear between hit testing and walking their parents.
        guard let leaf = Self.hit(point,in:scope) else { return .paused }
        guard let element else { return .ready(nil) }
        guard let rect = Hint.bounds(element), rect.contains(point),
              Self.ancestors(of:leaf,in:scope.window).contains(element) else { return .paused }
        guard nested || jumping, let bar = Hint.related(element,kAXVerticalScrollBarAttribute),
              let value = Hint.attribute(bar,kAXValueAttribute) as? Double else { return .ready(nil) }
        // AppKit scroll bars expose a normalized value without min/max.
        let low = Hint.attribute(bar,kAXMinValueAttribute) as? Double ?? 0
        let high = Hint.attribute(bar,kAXMaxValueAttribute) as? Double ?? 1
        guard low < high, (low...high).contains(value) else { return .ready(nil) }
        return state(for:delta,bar:Bar(element:bar,value:value,low:low,high:high))
    }
}
