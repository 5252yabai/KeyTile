import AppKit

struct Hint {
    let element: AXUIElement
    var frame: CGRect
    let title: String
    var webRole: String? = nil
    var isTab = false
    var isPressGroup = false
    var isLocal = false
    var tabBar: AXUIElement?
    var webArea: AXUIElement?
    var identifier: String?
    var proof: ZoomProof?
    var textLink: TextLink?

    struct Identity: Hashable {
        let element: AXUIElement
        let webArea: AXUIElement?
        let identifier: String?
        let role: String?
        let title: String
    }
    var identity: Identity {
        Identity(element:element,webArea:webArea,identifier:identifier,role:webRole,title:title)
    }

    var usesPress: Bool { isLocal || isTab || isPressGroup || tabBar != nil || proof?.icon == true }
    var isIconCandidate: Bool {
        guard !title.isEmpty else { return false }
        switch webRole {
        case "AXLink", "AXButton", "AXPopUpButton", "AXMenuButton": return true
        default: return false
        }
    }
    var retriesHit: Bool { webRole != nil || isPressGroup }
    var center: CGPoint { CGPoint(x:frame.midX,y:frame.midY) }

    static let alphabet = Array("ASDFJKL;GHQWERTYUIOPZXCVBNM,.")
    static let keys = Dictionary(uniqueKeysWithValues:zip(codes.joined(), rows.joined()))
    static let limit = alphabet.count * alphabet.count

    static func code(_ index: Int, total: Int) -> String {
        let n = alphabet.count
        if total <= n { return String(alphabet[index]) }
        return String([alphabet[index / n],alphabet[index % n]])
    }

    static func attribute(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(e,name as CFString,&value) == .success ? value : nil
    }

    static func related(_ e: AXUIElement, _ name: String) -> AXUIElement? {
        guard let v = attribute(e,name), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }

    private static func pressAction(_ e: AXUIElement) -> Bool? {
        var names: CFArray?
        guard AXUIElementCopyActionNames(e,&names) == .success else { return nil }
        return (names as? [String])?.contains(kAXPressAction)
    }

    static func supportsPress(_ e: AXUIElement) -> Bool {
        pressAction(e) == true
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

    // A vertical tab strip can group the new-tab button immediately after the tab list.
    private static func tabBarContainer(_ button: AXUIElement) -> AXUIElement? {
        guard let buttons = related(button,kAXParentAttribute),
              let strip = related(buttons,kAXParentAttribute),
              let parts = attribute(strip,kAXChildrenAttribute) as? [AXUIElement],
              parts.count == 2, CFEqual(parts[1],buttons),
              attribute(parts[0],kAXRoleAttribute) as? String == kAXTabGroupRole else { return nil }
        return related(strip,kAXParentAttribute)
    }

    static func rangeBounds(_ element: AXUIElement, _ range: CFRange) -> CGRect? {
        var range = range, value: CFTypeRef?, rect = CGRect.zero
        guard let param = AXValueCreate(.cfRange,&range),
              AXUIElementCopyParameterizedAttributeValue(element,kAXBoundsForRangeParameterizedAttribute as CFString,
                                                          param,&value) == .success,
              let value, CFGetTypeID(value) == AXValueGetTypeID(),
              AXValueGetValue(value as! AXValue,.cgRect,&rect), !rect.isEmpty else { return nil }
        return rect
    }

    static func bounds(_ element: AXUIElement) -> CGRect? {
        guard let v = attribute(element,kAXPositionAttribute), CFGetTypeID(v) == AXValueGetTypeID(),
              let z = attribute(element,kAXSizeAttribute), CFGetTypeID(z) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(v as! AXValue,.cgPoint,&origin),
              AXValueGetValue(z as! AXValue,.cgSize,&size) else { return nil }
        return CGRect(origin:origin,size:size)
    }

    // An icon can belong to a button, but a nested button owns its own click.
    private func hitTest(at point: CGPoint, using system: AXUIElement) -> Hit {
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(system,Float(point.x),Float(point.y),&hit) == .success else { return .miss }
        // A non-interactive sibling overlay may span the whole tab bar.
        if let tabBar, let hit, let parent = Self.related(hit,kAXParentAttribute), CFEqual(parent,tabBar),
           Self.attribute(hit,kAXRoleAttribute) as? String == kAXGroupRole, !Self.supportsPress(hit),
           let bar = Self.bounds(tabBar), Self.bounds(hit) == bar { return .match }
        return classifyHit(hit,tabWindow:isTab ? Self.related(element,kAXWindowAttribute) : nil,
                           role:{ Self.attribute($0,kAXRoleAttribute) as? String },
                           parent:{ Self.related($0,kAXParentAttribute) },press:Self.pressAction)
    }

    func classifyHit(_ hit: AXUIElement?, tabWindow: AXUIElement? = nil,
                     role: (AXUIElement) -> String?, parent: (AXUIElement) -> AXUIElement?,
                     press: (AXUIElement) -> Bool?) -> Hit {
        var hit = hit
        var onlyGroups = isTab
        for _ in 0..<10 {
            guard let node = hit else { return .miss }
            if CFEqual(node,element) { return .match }
            if onlyGroups, let tabWindow, CFEqual(node,tabWindow) { return .match }
            let kind = onlyGroups || retriesHit ? role(node) : nil
            onlyGroups = onlyGroups && kind == kAXGroupRole
            if isPressGroup && (kind == nil || kind == kAXOutlineRole || kind == kAXRowRole) {
                return .miss
            }
            if retriesHit, let kind, Self.webControl(node,role:kind) { return .miss }
            let action = press(node)
            if isPressGroup && action == nil { return .miss }
            if action == true {
                if webRole == "AXRow" || isPressGroup, let owner = parent(node),
                   CFEqual(owner,element) { return .child }
                return .miss
            }
            hit = parent(node)
        }
        return .miss
    }

    struct WebRetry {
        static let delay = 10_000
        private let final: ContinuousClock.Instant
        private var middle: ContinuousClock.Instant?
        private(set) var due: ContinuousClock.Instant

        init(start: ContinuousClock.Instant) {
            due = start + .milliseconds(2)
            middle = start + .milliseconds(4)
            final = start + .microseconds(Self.delay)
        }

        init(groupStart: ContinuousClock.Instant) {
            due = groupStart + .milliseconds(2)
            middle = groupStart + .milliseconds(7)
            final = groupStart + .milliseconds(20)
        }

        // Keep the last check anchored to the start, even if an earlier probe was slow.
        mutating func retryAfterMiss() -> Bool {
            guard due < final else { return false }
            due = middle ?? final
            middle = nil
            return true
        }
    }

    func reachable(probe: () -> Hit) -> Bool {
        let hit = probe()
        guard hit == .miss, retriesHit else { return hit == .match }
        // Chromium may initially return the content behind a sticky header.
        usleep(useconds_t(WebRetry.delay))
        let retry = probe()
        // Slack sometimes still reports AXOutline after 10 ms. Only wait again for a chosen group.
        guard retry == .miss, isPressGroup else { return retry == .match }
        usleep(20_000)
        return probe() == .match
    }

    func ownsText(_ text: AXUIElement) -> Bool {
        var node = text
        for _ in 0..<10 {
            guard let parent = Self.related(node,kAXParentAttribute) else { return false }
            if CFEqual(parent,element) { return true }
            guard let role = Self.attribute(parent,kAXRoleAttribute) as? String,
                  role != "AXWebArea", !Self.webControl(parent,role:role), !Self.supportsPress(parent) else { return false }
            node = parent
        }
        return false
    }

    static func webArea(at point: CGPoint, pid: pid_t) async -> AXUIElement? {
        guard let url = NSRunningApplication(processIdentifier:pid)?.bundleURL,
              let browser = Bundle(url:url), isChromiumBrowser(browser),
              let window = focusedWindow(pid) else { return nil }
        var stack = [window]
        for _ in 0..<160 {
            guard !Task.isCancelled, let element = stack.popLast() else { break }
            let (role,children) = node(element)
            if role == "AXWebArea" {
                if let parent = related(element,kAXParentAttribute), bounds(parent)?.contains(point) == true {
                    return element
                }
                continue
            }
            stack.append(contentsOf:children)
        }
        return nil
    }

    private static func zoomPage(_ area: AXUIElement, pinched: Bool = false) -> ZoomPage? {
        guard let parent = related(area,kAXParentAttribute),
              attribute(parent,kAXRoleAttribute) as? String == kAXScrollAreaRole,
              let viewport = bounds(parent), let content = bounds(area),
              let page = ZoomPage(content:content,viewport:viewport,pinched:pinched) else { return nil }
        var pid: pid_t = 0
        guard AXUIElementGetPid(area,&pid) == .success,
              let url = NSRunningApplication(processIdentifier:pid)?.bundleURL,
              let browser = Bundle(url:url), isChromiumBrowser(browser) else { return nil }
        return page
    }

    func matchesGroup(at point: CGPoint, bounds: CGRect?, enabled: Bool?, role: String?, press: Bool) -> Bool {
        guard let bounds else { return false }
        return enabled == true && role == kAXGroupRole && press &&
            bounds.size == frame.size && bounds.midX == point.x && bounds.midY == point.y
    }

    func stillValid(at point: CGPoint) -> Bool {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system,0.1)
        if isPressGroup && proof == nil {
            // A group can move or become disabled while the hit test catches up.
            guard reachable(probe:{ hitTest(at:point,using:system) }),
                  webArea.flatMap({ Self.zoomPage($0,pinched:false) }) == nil else { return false }
            return matchesGroup(at:point,bounds:Self.bounds(element),
                                enabled:Self.attribute(element,kAXEnabledAttribute) as? Bool,
                                role:Self.attribute(element,kAXRoleAttribute) as? String,press:Self.supportsPress(element))
        }
        guard Self.attribute(element,kAXEnabledAttribute) as? Bool == true else { return false }
        if let webRole {
            guard Self.attribute(element,kAXRoleAttribute) as? String == webRole,
                  Self.webControl(element,role:webRole) else { return false }
        } else if !Self.supportsPress(element) { return false }
        // An uncorrected hint can also become stale if the page was pinched after opening.
        let page = webArea.flatMap { Self.zoomPage($0,pinched:proof != nil) }
        if let proof {
            guard let page,
                  page.content == proof.content, page.viewport == proof.viewport,
                  Self.bounds(element) == proof.original, proof.target.contains(point) else { return false }
            let currentName = [kAXTitleAttribute,kAXDescriptionAttribute]
                .compactMap { Self.attribute(element,$0) as? String }.first(where:{ !$0.isEmpty }) ?? ""
            // During pinch the renderer hit test ignores pan too. Only use it for window ownership.
            var hit: AXUIElement?
            guard currentName == title, !proof.icon || Self.supportsPress(element),
                  AXUIElementCopyElementAtPosition(system,Float(point.x),Float(point.y),&hit) == .success,
                  let hit, let window = Self.related(hit,kAXWindowAttribute),
                  let owner = Self.related(element,kAXWindowAttribute) else { return false }
            return CFEqual(window,owner)
        }
        guard page == nil else { return false }
        if usesPress {
            if isTab, Self.attribute(element,kAXSubroleAttribute) as? String != "AXTabButton" { return false }
            if let tabBar {
                guard Self.attribute(element,kAXRoleAttribute) as? String == kAXButtonRole,
                      let current = Self.tabBarContainer(element), CFEqual(current,tabBar) else { return false }
            }
            guard Self.bounds(element)?.contains(point) == true else { return false }
        }
        return reachable { hitTest(at:point,using:system) }
    }

    enum Selection { case invalid, pressed, failed, pointer }

    func select(moveOnly: Bool, right: Bool, double: Bool, current: () -> Bool, valid: () -> Bool,
                press: (AXUIElement) -> Bool) -> Selection {
        guard current(), valid(), !isPressGroup || current() else { return .invalid }
        guard usesPress && !moveOnly && !right && !double else { return .pointer }
        return press(element) ? .pressed : .failed
    }

    static func press(_ element: AXUIElement) -> Bool {
        // A press can finish after the hit-test timeout. Never repeat it on failure.
        AXUIElementSetMessagingTimeout(element,0.5)
        defer { AXUIElementSetMessagingTimeout(element,0) }
        return AXUIElementPerformAction(element,kAXPressAction as CFString) == .success
    }

    static func document(_ window: AXUIElement) -> String? {
        attribute(window,kAXDocumentAttribute) as? String
    }

    static func focusedWindow(_ pid: pid_t) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app,0.12)
        // The nonactivating overlay takes key focus but never becomes the main window.
        return related(app,pid == getpid() ? kAXMainWindowAttribute : kAXFocusedWindowAttribute)
    }

    private static let treeKeys = [kAXRoleAttribute,kAXChildrenAttribute] as CFArray

    private static func node(_ element: AXUIElement) -> (String,[AXUIElement]) {
        var values: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(element,treeKeys,[],&values) == .success,
              let fields = values as? [AnyObject], fields.count == 2, let role = fields[0] as? String else {
            return (attribute(element,kAXRoleAttribute) as? String ?? "",
                    attribute(element,kAXChildrenAttribute) as? [AXUIElement] ?? [])
        }
        let children = fields[1] as? [AXUIElement] ?? []
        if children.count > 20, [kAXListRole,kAXTableRole,kAXOutlineRole,kAXScrollAreaRole].contains(role),
           let visible = attribute(element,kAXVisibleChildrenAttribute) as? [AXUIElement], !visible.isEmpty {
            return (role,visible)
        }
        return (role,children)
    }

    static func isCandidate(role: String, semantic: Bool, press: @autoclosure () -> Bool) -> Bool {
        ![kAXToolbarRole,kAXStaticTextRole,kAXScrollAreaRole,kAXWindowRole].contains(role) && (semantic || press())
    }

    // Require both a web URL handler and Chromium resources. Other macOS apps
    // can expose the same accessibility attribute, including desktop editors.
    static func isChromiumBrowser(_ bundle: Bundle) -> Bool {
        guard let types = bundle.object(forInfoDictionaryKey:"CFBundleURLTypes") as? [[String:Any]],
              types.contains(where:{ ($0["CFBundleURLSchemes"] as? [String])?.contains("https") == true }),
              let folder = bundle.privateFrameworksURL,
              let frameworks = try? FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil)
        else { return false }
        return frameworks.contains {
            $0.pathExtension == "framework" &&
                FileManager.default.fileExists(atPath:$0.appendingPathComponent("Resources/chrome_100_percent.pak").path)
        }
    }

    // Chromium may return .notImplemented after accepting the request. Check the flag.
    static func requestWebAccessibility(_ pid: pid_t) async -> Bool {
        guard !Task.isCancelled,
              let url = NSRunningApplication(processIdentifier:pid)?.bundleURL,
              let bundle = Bundle(url:url), isChromiumBrowser(bundle) else { return false }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app,0.12)
        let key = "AXEnhancedUserInterface"
        guard attribute(app,key) as? Bool == false, !Task.isCancelled,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return false }
        _ = AXUIElementSetAttributeValue(app,key as CFString,kCFBooleanTrue)
        return attribute(app,key) as? Bool == true
    }

    // Chromium delays renderer accessibility by about two seconds. Keep that wait
    // separate from the scan budget and stop early when the document is ready.
    static func waitForWeb(_ scope: HintScope, since start: ContinuousClock.Instant) async {
        let clock = ContinuousClock()
        let deadline = start + .milliseconds(2600)
        while !Task.isCancelled, clock.now < deadline {
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == scope.pid,
                  let window = focusedWindow(scope.pid), CFEqual(window,scope.window) else { return }
            var stack = [window]
            for _ in 0..<128 {
                guard !Task.isCancelled, clock.now < deadline, let element = stack.popLast() else { break }
                let (role,children) = node(element)
                if role == "AXWebArea" && !children.isEmpty { return }
                stack.append(contentsOf:children)
            }
            try? await clock.sleep(until:min(clock.now + .milliseconds(200),deadline))
        }
    }

    // Ask Chromium for a short list of visible controls without walking the window first.
    private static func webPreview(_ scope: HintScope, frame: CGRect?, pinched: Set<CFHashCode>) -> WebPreview? {
        guard let rect = frame?.intersection(scope.screen), !rect.isEmpty,
              let url = NSRunningApplication(processIdentifier:scope.pid)?.bundleURL,
              let browser = Bundle(url:url), isChromiumBrowser(browser) else { return nil }
        let app = AXUIElementCreateApplication(scope.pid)
        AXUIElementSetMessagingTimeout(app,0.12)
        var cursor: AXUIElement?
        guard AXUIElementCopyElementAtPosition(app,Float(rect.midX),Float(rect.midY),&cursor) == .success else { return nil }
        let keys = [kAXRoleAttribute,kAXParentAttribute] as CFArray
        for _ in 0..<24 {
            var values: CFArray?
            guard !Task.isCancelled, let element = cursor,
                  AXUIElementCopyMultipleAttributeValues(element,keys,[],&values) == .success,
                  let fields = values as? [AnyObject], fields.count == 2,
                  CFGetTypeID(fields[1]) == AXUIElementGetTypeID() else { return nil }
            cursor = (fields[1] as! AXUIElement)
            guard fields[0] as? String == "AXWebArea" else { continue }
            guard let parent = cursor, attribute(parent,kAXRoleAttribute) as? String == kAXScrollAreaRole,
                  related(element,kAXWindowAttribute) == scope.window,
                  !pinched.contains(CFHash(element)), zoomPage(element) == nil else { return nil }
            let query: [String:Any] = ["AXSearchKey":["AXLinkSearchKey","AXControlSearchKey","AXButtonSearchKey"],
                                        "AXVisibleOnly":true,"AXResultsLimit":16,"AXDirection":"AXDirectionNext"]
            var result: CFTypeRef?
            guard AXUIElementCopyParameterizedAttributeValue(element,"AXUIElementsForSearchPredicate" as CFString,
                      query as CFDictionary,&result) == .success,
                  let controls = result as? [AXUIElement], !controls.isEmpty else { return nil }
            return WebPreview(area:element,controls:controls)
        }
        return nil
    }

    static func scan(_ scope: HintScope, pinched: Set<CFHashCode> = [], preview: @MainActor ([Hint]) -> Void) async -> HintScan? {
        await scan(scope,pinched:pinched,isolation:scope.axIsolation,preview:preview)
    }

    private static func scan(_ scope: HintScope, pinched: Set<CFHashCode>, isolation: isolated (any Actor)?,
                             preview: @MainActor ([Hint]) -> Void) async -> HintScan? {
        var zoomed = [AXUIElement:ZoomPage]()
        let window = scope.window, screen = scope.screen
        let initialFrame = bounds(window)
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system,0.12)
        let attributes = [kAXEnabledAttribute,kAXPositionAttribute,kAXSizeAttribute,
                          kAXTitleAttribute,kAXDescriptionAttribute,kAXHelpAttribute,kAXIdentifierAttribute] as CFArray
        let priority = webPreview(scope,frame:initialFrame,pinched:pinched)
        let found = await collect(scope,priority:priority,isolation:isolation,inspect:{ e, webArea, tree in
            let (role,children) = node(e)
            let inWeb = webArea != nil
            if let webArea, role == kAXStaticTextRole {
                if zoomed[webArea] != nil, let frame = bounds(e), frame.height >= 8,
                   let text = attribute(e,kAXValueAttribute) as? String {
                    zoomed[webArea]?.addText(text,frame,element:e)
                }
                return nil
            }
            if !inWeb && role == "AXWebArea" {
                zoomed[e] = zoomPage(e,pinched:pinched.contains(CFHash(e)))
                tree.append(children,in:e)
                return nil
            }
            let semantic = inWeb && webControl(e,role:role)
            tree.append(children,in:webArea,row:semantic && role == "AXRow" ? e : nil)
            guard isCandidate(role:role,semantic:semantic,press:supportsPress(e)) else { return nil }
            var values: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(e,attributes,[],&values) == .success,
                  let fields = values as? [AnyObject], fields.count == 7, fields[0] as? Bool == true,
                  CFGetTypeID(fields[1]) == AXValueGetTypeID(), CFGetTypeID(fields[2]) == AXValueGetTypeID() else { return nil }
            var origin = CGPoint.zero, size = CGSize.zero
            guard AXValueGetValue(fields[1] as! AXValue,.cgPoint,&origin),
                  AXValueGetValue(fields[2] as! AXValue,.cgSize,&size),
                  size.width > 0, size.height > 0 else { return nil }
            var frame = CGRect(origin:origin,size:size)
            // Expanded tree items include every descendant. Aim only at the header.
            if semantic && role == "AXRow", let header = children.first,
               let value = attribute(header,kAXSizeAttribute), CFGetTypeID(value) == AXValueGetTypeID(),
               AXValueGetValue(value as! AXValue,.cgSize,&size), size.height > 0 {
                frame.size.height = min(frame.height,size.height)
            }
            if inWeb && (frame.height < 2 || frame.width < 2) { return nil }
            let point = CGPoint(x:frame.midX,y:frame.midY)
            // A pinch scales AX frames, but the visual viewport can pan independently.
            if let webArea, zoomed[webArea] != nil {
                guard semantic || role == kAXGroupRole, role != "AXRow", frame.height >= 8, frame.width >= 8 else { return nil }
                let name = fields[3...4].compactMap { $0 as? String }.first(where:{ !$0.isEmpty }) ?? ""
                let hint = Hint(element:e,frame:frame,title:name,webRole:semantic ? role : nil,
                                isPressGroup:role == kAXGroupRole,webArea:webArea,identifier:fields[6] as? String)
                zoomed[webArea]?.controls.append(hint)
                if role == kAXButtonRole { zoomed[webArea]?.addText(name,frame) }
                return nil
            }
            guard screen.contains(point) else { return nil }
            let title = fields[3...5].compactMap { $0 as? String }.joined(separator:" ")
            let tab = !inWeb && role == kAXRadioButtonRole &&
                attribute(e,kAXSubroleAttribute) as? String == "AXTabButton"
            return Hint(element:e,frame:frame.offsetBy(dx:-screen.minX,dy:-screen.minY),title:title,
                        webRole:semantic ? role : nil,isTab:tab,isPressGroup:role == kAXGroupRole,isLocal:scope.pid == getpid(),
                        tabBar:!inWeb && role == kAXButtonRole ? tabBarContainer(e) : nil,
                        webArea:webArea,identifier:fields[6] as? String)
        },probe:{ hint in
            let point = CGPoint(x:hint.center.x+screen.minX,y:hint.center.y+screen.minY)
            return hint.hitTest(at:point,using:system)
        },isCurrent:{
            guard let current = focusedWindow(scope.pid) else { return false }
            return CFEqual(current,window) && document(current) == scope.document && bounds(current) == initialFrame
        },preview:preview)
        guard let found else { return nil }
        return HintScan(hints:found,pages:zoomed)
    }

    private var positionKey: [Int] { [Int(center.x),Int(center.y)] }

    static func unique(_ found: [Hint], keeping first: [Hint] = []) -> [Hint] {
        let links = found.filter { $0.webRole == "AXLink" }
        var seen = Set(first.map(\.positionKey))
        return first + found.sorted { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
            .filter { hint in
                if hint.webRole == "AXRow", links.contains(where:{ hint.frame.contains($0.center) }) { return false }
                return seen.insert(hint.positionKey).inserted
            }
            .sorted { ($0.frame.midY,$0.frame.midX) < ($1.frame.midY,$1.frame.midX) }
    }
}
