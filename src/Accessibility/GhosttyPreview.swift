import AppKit

// Ghostty exposes the OSC 8 destination as static text beside the scroll area
// only during Command-hover. Send movement to that process, never a click.
struct GhosttyPreview {
    let scope: HintScope
    let area: AXUIElement
    let group: AXUIElement
    let clip: CGRect
    private var bypassCapture = true

    static func supported(_ pid: pid_t) -> Bool {
        NSRunningApplication(processIdentifier:pid)?.bundleIdentifier == "com.mitchellh.ghostty"
    }

    init?(_ scope: HintScope, area: AXUIElement, clip: CGRect) {
        guard Self.supported(scope.pid), CGPreflightPostEventAccess(),
              let parent = Hint.related(area,kAXParentAttribute),
              let group = Hint.related(parent,kAXParentAttribute) else { return nil }
        self.scope = scope
        self.area = area
        self.group = group
        self.clip = clip
    }

    private func urls() -> [URL] {
        func children(_ item: AXUIElement) -> [AXUIElement] {
            Hint.attribute(item,kAXChildrenAttribute) as? [AXUIElement] ?? []
        }
        // SwiftUI may insert an extra group when the banner first appears.
        let items = children(group)
        let groups = items.filter { Hint.attribute($0,kAXRoleAttribute) as? String == kAXGroupRole }
        return (items + groups.flatMap(children)).compactMap {
            guard Hint.attribute($0,kAXRoleAttribute) as? String == kAXStaticTextRole,
                  let value = Hint.attribute($0,kAXValueAttribute) as? String else { return nil }
            return TextLink.webURL(value)
        }
    }

    private func hover(_ point: CGPoint, flags: CGEventFlags) {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == scope.pid,
              Hint.focusedWindow(scope.pid) == scope.window,
              let event = CGEvent(mouseEventSource:nil,mouseType:.mouseMoved,mouseCursorPosition:point,
                                  mouseButton:.left) else { return }
        event.flags = flags
        event.postToPid(scope.pid)
    }

    mutating func url(at frame: CGRect) async -> URL? {
        let point = CGPoint(x:frame.midX+scope.screen.minX,y:frame.midY+scope.screen.minY)
        var hit: AXUIElement?
        guard !Task.isCancelled, clip.contains(point), let cursor = CGEvent(source:nil)?.location,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == scope.pid,
              Hint.focusedWindow(scope.pid) == scope.window,
              AXUIElementCopyElementAtPosition(AXUIElementCreateApplication(scope.pid),
                                               Float(point.x),Float(point.y),&hit) == .success,
              hit == area else { return nil }
        let reset = hypot(point.x-cursor.x,point.y-cursor.y) < 16 || !clip.contains(cursor)
            ? CGPoint(x:clip.minX+2,y:clip.minY+2) : cursor
        // Shift releases mouse capture in TUIs like Herdr. Ghostty only
        // refreshes links on cell changes, so let it clear the prior preview.
        for bypass in [bypassCapture, !bypassCapture] {
            hover(reset,flags:.maskShift)
            for _ in 0..<6 {
                try? await Task.sleep(for:.milliseconds(10))
                guard !Task.isCancelled else { return nil }
                if urls().isEmpty { break }
            }
            guard urls().isEmpty else { return nil }
            guard !Task.isCancelled, CGEvent(source:nil)?.location == cursor else { return nil }
            hover(point,flags:bypass ? [.maskShift,.maskCommand] : .maskCommand)
            defer { hover(reset,flags:.maskShift) }
            for _ in 0..<5 {
                try? await Task.sleep(for:.milliseconds(12))
                guard !Task.isCancelled, CGEvent(source:nil)?.location == cursor else { return nil }
                let found = urls()
                if found.count == 1 {
                    bypassCapture = bypass
                    return found[0]
                }
            }
        }
        return nil
    }
}
