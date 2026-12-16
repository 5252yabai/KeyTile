import AppKit

// Frames and points stay in global Quartz coordinates until the overlay draws them.
struct ScrollTarget {
    let scope: HintScope
    let focus: AXUIElement?
    let element: AXUIElement?
    let frame: CGRect
    let point: CGPoint
    let windowBounds: CGRect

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
            for node in path {
                let role = roles[node] ?? (Hint.attribute(node,kAXRoleAttribute) as? String ?? "")
                roles[node] = role
                if role == kAXScrollAreaRole || role == "AXWebArea" {
                    guard let rect = Hint.bounds(node), rect.contains(point) else { continue }
                    clip = clip.intersection(rect)
                    if area == nil { area = node }
                } else if fallback == nil && [kAXTextAreaRole,kAXListRole,kAXTableRole,kAXOutlineRole].contains(role) {
                    fallback = node
                }
            }
            if let web = area, roles[web] == "AXWebArea" {
                for group in path.prefix(while:{ $0 != web }) where roles[group] == kAXGroupRole {
                    let box = webGroups[group] ?? overflowPane(group,inside:clip) ?? .null
                    webGroups[group] = box
                    if box.contains(point) {
                        area = group
                        clip = box
                        break
                    }
                }
            }
            guard let node = area ?? fallback else { continue }
            if area == nil, let rect = Hint.bounds(node) { clip = clip.intersection(rect) }
            guard clip.width >= 70, clip.height >= 70, clip.contains(point) else { continue }
            let candidate = ScrollTarget(scope:scope,focus:focus,element:node,frame:clip,point:point,windowBounds:bounds)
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

    enum State { case ready, edge, invalid }

    func state(for delta: Int32) async -> State {
        guard !Task.isCancelled, Hint.focusedWindow(scope.pid) == scope.window,
              Hint.bounds(scope.window) == windowBounds,
              Hint.document(scope.window) == scope.document, Self.focused(scope.pid) == focus,
              let leaf = Self.hit(point,in:scope) else { return .invalid }
        guard let element else { return .ready }
        guard let rect = Hint.bounds(element), rect.contains(point),
              Self.ancestors(of:leaf,in:scope.window).contains(element) else { return .invalid }
        if let bar = Hint.related(element,kAXVerticalScrollBarAttribute),
           let value = Hint.attribute(bar,kAXValueAttribute) as? Double {
            // AppKit scroll bars expose a normalized value without min/max.
            let low = Hint.attribute(bar,kAXMinValueAttribute) as? Double ?? 0
            let high = Hint.attribute(bar,kAXMaxValueAttribute) as? Double ?? 1
            if low < high && (delta > 0 ? value == low : value == high) { return .edge }
        }
        return .ready
    }
}
