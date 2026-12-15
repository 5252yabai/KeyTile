import AppKit

struct Hint {
    let element: AXUIElement
    let frame: CGRect
    let title: String
    var webRole: String? = nil
    var isTab = false
    var center: CGPoint { CGPoint(x:frame.midX,y:frame.midY) }

    static let alphabet = Array("ASDFJKL;GHQWERTYUIOPZXCVBNM,.")
    static let keys = Dictionary(uniqueKeysWithValues:zip(codes.joined(), rows.joined()))
    static let limit = alphabet.count * alphabet.count

    static func code(_ index: Int, total: Int) -> String {
        let n = alphabet.count
        if total <= n { return String(alphabet[index]) }
        return String([alphabet[index / n],alphabet[index % n]])
    }

    func matches(_ query: String) -> Bool {
        query.isEmpty || title.localizedCaseInsensitiveContains(query)
    }

    private static func attribute(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(e,name as CFString,&value) == .success ? value : nil
    }

    private static func related(_ e: AXUIElement, _ name: String) -> AXUIElement? {
        guard let v = attribute(e,name), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }

    private static func supportsPress(_ e: AXUIElement) -> Bool {
        var names: CFArray?
        return AXUIElementCopyActionNames(e,&names) == .success &&
            (names as? [String])?.contains(kAXPressAction) == true
    }

    // Chromium exposes these controls even when its action list omits AXPress.
    static func webControl(_ role: String, subrole: String? = nil) -> Bool {
        switch role {
        case "AXLink", "AXButton", "AXCheckBox", "AXRadioButton", "AXPopUpButton",
             "AXComboBox", "AXTextField", "AXTextArea", "AXMenuButton", "AXMenuItem",
             "AXSwitch", "AXDisclosureTriangle", "AXTab": return true
        case "AXRow": return subrole == "AXOutlineRow"
        default: return false
        }
    }

    private static func webControl(_ element: AXUIElement, role: String) -> Bool {
        webControl(role,subrole:role == "AXRow" ? attribute(element,kAXSubroleAttribute) as? String : nil)
    }

    // An icon can belong to a button, but a nested button owns its own click.
    private func hitTest(at point: CGPoint, using system: AXUIElement) -> Bool {
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(system,Float(point.x),Float(point.y),&hit) == .success else { return false }
        // Helium returns a chain of sidebar groups instead of a tab at this point.
        let tabWindow = isTab ? Self.related(element,kAXWindowAttribute) : nil
        var onlyGroups = isTab
        for _ in 0..<10 {
            guard let node = hit else { return false }
            if CFEqual(node,element) { return true }
            if onlyGroups {
                if let tabWindow, CFEqual(node,tabWindow) { return true }
                onlyGroups = Self.attribute(node,kAXRoleAttribute) as? String == kAXGroupRole
            }
            if webRole != nil, let role = Self.attribute(node,kAXRoleAttribute) as? String,
               Self.webControl(node,role:role) { return false }
            if Self.supportsPress(node) { return false }
            hit = Self.related(node,kAXParentAttribute)
        }
        return false
    }

    private func reachable(at point: CGPoint, using system: AXUIElement) -> Bool {
        if hitTest(at:point,using:system) { return true }
        guard webRole != nil else { return false }
        // Chromium may initially return the content behind a sticky header.
        usleep(10000)
        return hitTest(at:point,using:system)
    }

    func stillValid(at point: CGPoint) -> Bool {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system,0.1)
        guard Self.attribute(element,kAXEnabledAttribute) as? Bool == true else { return false }
        if let webRole {
            guard Self.attribute(element,kAXRoleAttribute) as? String == webRole,
                  Self.webControl(element,role:webRole) else { return false }
        } else if !Self.supportsPress(element) { return false }
        if isTab {
            guard Self.attribute(element,kAXSubroleAttribute) as? String == "AXTabButton",
                  let v = Self.attribute(element,kAXPositionAttribute), CFGetTypeID(v) == AXValueGetTypeID(),
                  let z = Self.attribute(element,kAXSizeAttribute), CFGetTypeID(z) == AXValueGetTypeID() else { return false }
            var origin = CGPoint.zero, size = CGSize.zero
            guard AXValueGetValue(v as! AXValue,.cgPoint,&origin), AXValueGetValue(z as! AXValue,.cgSize,&size),
                  CGRect(origin:origin,size:size).contains(point) else { return false }
        }
        return reachable(at:point,using:system)
    }

    static func focusedWindow(_ pid: pid_t) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app,0.12)
        return related(app,kAXFocusedWindowAttribute)
    }

    static func scan(_ scope: HintScope) async -> [Hint] {
        let window = scope.window, screen = scope.screen
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system,0.12)
        let attributes = [kAXEnabledAttribute,kAXPositionAttribute,kAXSizeAttribute,
                          kAXTitleAttribute,kAXDescriptionAttribute,kAXHelpAttribute] as CFArray
        var stack = [(window,false)]
        var webAreas = [AXUIElement]()
        var found = [Hint]()
        let start = ProcessInfo.processInfo.systemUptime
        while !Task.isCancelled, ProcessInfo.processInfo.systemUptime - start < 1.2 {
            // Inspect the window controls before a long document consumes the scan budget.
            if stack.isEmpty, let area = webAreas.popLast() { stack.append((area,true)) }
            guard let (e,inWeb) = stack.popLast() else { break }
            let role = attribute(e,kAXRoleAttribute) as? String ?? ""
            if inWeb && role == kAXStaticTextRole { continue }
            let children = attribute(e,kAXChildrenAttribute) as? [AXUIElement] ?? []
            if !inWeb && role == "AXWebArea" {
                webAreas.append(contentsOf:children.reversed())
                continue
            }
            for child in children.reversed() { stack.append((child,inWeb)) }
            let semantic = inWeb && webControl(e,role:role)
            guard ![kAXGroupRole,kAXToolbarRole,kAXStaticTextRole,kAXScrollAreaRole,kAXWindowRole].contains(role),
                  semantic || supportsPress(e) else { continue }
            var values: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(e,attributes,[],&values) == .success,
                  let fields = values as? [AnyObject], fields.count == 6, fields[0] as? Bool == true,
                  CFGetTypeID(fields[1]) == AXValueGetTypeID(), CFGetTypeID(fields[2]) == AXValueGetTypeID() else { continue }
            var origin = CGPoint.zero, size = CGSize.zero
            guard AXValueGetValue(fields[1] as! AXValue,.cgPoint,&origin),
                  AXValueGetValue(fields[2] as! AXValue,.cgSize,&size),
                  size.width > 0, size.height > 0 else { continue }
            var frame = CGRect(origin:origin,size:size)
            // Expanded tree items include every descendant. Aim only at the header.
            if semantic && role == "AXRow", let header = children.first,
               let value = attribute(header,kAXSizeAttribute), CFGetTypeID(value) == AXValueGetTypeID(),
               AXValueGetValue(value as! AXValue,.cgSize,&size), size.height > 0 {
                frame.size.height = min(frame.height,size.height)
            }
            if inWeb && (frame.height < 2 || frame.width < 2) { continue }
            let point = CGPoint(x:frame.midX,y:frame.midY)
            guard screen.contains(point) else { continue }
            let title = fields.dropFirst(3).compactMap { $0 as? String }.joined(separator:" ")
            let tab = !inWeb && role == kAXRadioButtonRole &&
                attribute(e,kAXSubroleAttribute) as? String == "AXTabButton"
            let hint = Hint(element:e,frame:frame.offsetBy(dx:-screen.minX,dy:-screen.minY),title:title,
                            webRole:semantic ? role : nil,isTab:tab)
            if hint.reachable(at:point,using:system) { found.append(hint) }
        }
        return unique(found)
    }

    static func unique(_ found: [Hint]) -> [Hint] {
        let links = found.filter { $0.webRole == "AXLink" }
        var seen = Set<[Int]>()
        return found.sorted { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
            .filter { hint in
                if hint.webRole == "AXRow", links.contains(where:{ hint.frame.contains($0.center) }) { return false }
                return seen.insert([Int(hint.center.x),Int(hint.center.y)]).inserted
            }
            .sorted { ($0.frame.midY,$0.frame.midX) < ($1.frame.midY,$1.frame.midX) }
    }
}
