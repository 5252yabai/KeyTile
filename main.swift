import AppKit
import Carbon
import ScreenCaptureKit

let rows = [Array("QWERTYUIOP"), Array("ASDFGHJKL;"), Array("ZXCVBNM,./")]
let codes: [[UInt16]] = [
    [12,13,14,15,17,16,32,34,31,35],
    [0,1,2,3,5,4,38,40,37,41],
    [6,7,8,9,11,45,46,43,47,44]
]
let mint = NSColor(srgbRed: 0.32, green: 1, blue: 0.81, alpha: 1)

struct Grid {
    var bounds: CGRect
    var columns: Int
    var history: [CGRect] = []
    var rect: CGRect { history.last ?? bounds }
    var center: CGPoint { CGPoint(x: rect.midX, y: rect.midY) }
    var divisible: Bool { rect.width >= CGFloat(count) && rect.height >= 3 }
    var count: Int { history.isEmpty ? rows[0].count : columns }
    func cell(_ row: Int, _ col: Int) -> CGRect {
        let w = rect.width / CGFloat(count), h = rect.height / 3
        return CGRect(x: rect.minX + CGFloat(col)*w, y: rect.minY + CGFloat(row)*h, width: w, height: h)
    }
    @discardableResult mutating func select(_ key: UInt16) -> Bool {
        guard divisible else { return false }
        for r in rows.indices {
            if let c = codes[r].prefix(count).firstIndex(of: key) {
                history.append(cell(r,c))
                return true
            }
        }
        return false
    }
    mutating func move(_ dx: CGFloat, _ dy: CGFloat) {
        let x = min(max(center.x + dx, 0), bounds.width - 1)
        let y = min(max(center.y + dy, 0), bounds.height - 1)
        history.append(CGRect(x:x, y:y, width:0, height:0))
    }
}

final class Overlay: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    var handle: ((NSEvent) -> Void)?
    override func keyDown(with event: NSEvent) { handle?(event) }
    var onHide: (() -> Void)?
    override func orderOut(_ sender: Any?) {
        onHide?()
        super.orderOut(sender)
    }
    override func resignKey() {
        super.resignKey()
        if isVisible { orderOut(nil) }
    }
}

// Cache only the label artwork. Positions and targets always come from the current scan.
private struct Badge: Hashable {
    let code: String
    let typed: Int
    let hover: Bool

    func image(size: CGSize) -> NSImage {
        let ink = hover ? NSColor(srgbRed:0.48,green:0.22,blue:0.02,alpha:1)
                        : NSColor(srgbRed:0.19,green:0.20,blue:0.52,alpha:1)
        let paper = hover ? NSColor(srgbRed:1,green:0.94,blue:0.78,alpha:0.72)
                          : NSColor(srgbRed:0.94,green:0.95,blue:1,alpha:0.72)
        let font = NSFont.monospacedSystemFont(ofSize:11,weight:.bold)
        let image = NSImage(size:size,flipped:true) { bounds in
            let rect = bounds.insetBy(dx:1,dy:1)
            let path = NSBezierPath(roundedRect:rect,xRadius:4,yRadius:4)
            paper.setFill()
            path.fill()
            ink.withAlphaComponent(0.58).setStroke()
            path.lineWidth = 0.75
            path.stroke()
            let content = rect.insetBy(dx:2,dy:0)
            let cellWidth = content.width/CGFloat(code.count)
            for (index,key) in code.enumerated() {
                let typed = index < self.typed
                let cell = CGRect(x:content.minX+CGFloat(index)*cellWidth,y:rect.minY,width:cellWidth,height:rect.height)
                if typed {
                    ink.withAlphaComponent(0.88).setFill()
                    NSBezierPath(roundedRect:cell.insetBy(dx:0,dy:0.5),xRadius:2,yRadius:2).fill()
                }
                let text = String(key) as NSString
                let attrs: [NSAttributedString.Key:Any] = [.font:font,.foregroundColor:typed ? NSColor.white : ink]
                let size = text.size(withAttributes:attrs)
                text.draw(at:CGPoint(x:cell.midX-size.width/2,y:cell.midY-size.height/2),withAttributes:attrs)
            }
            return true
        }
        image.cacheMode = .always
        return image
    }
}

final class Canvas: NSView {
    override var isFlipped: Bool { true }
    var grid = Grid(bounds:.zero, columns:4) { didSet { needsDisplay = true } }
    var snapshot: NSImage? { didSet { needsDisplay = true } }
    var notice = "" { didSet { needsDisplay = true } }
    let search = NSTextField()
    private var labels = HintLabels()
    private var displayedScope: HintScope?
    private var assigned = [String]()
    var hints = [Hint]() { didSet { displayedScope = nil; assigned = []; needsDisplay = true } }
    var hintMode = false { didSet { needsDisplay = true } }
    var query = "" { didSet { needsDisplay = true } }
    var prefix = "" { didSet { needsDisplay = true } }
    var hover = false { didSet { needsDisplay = true } }
    var preparingWeb = false { didSet { needsDisplay = true } }
    var loading = false { didSet { needsDisplay = true } }
    var snap: Hint? {
        guard !grid.history.isEmpty, grid.divisible, snapshot == nil, !hintMode else { return nil }
        let center = grid.center
        func distance(_ hint: Hint) -> CGFloat { hypot(hint.center.x-center.x,hint.center.y-center.y) }
        return hints.filter { grid.rect.contains($0.center) && distance($0) <= 12 }
            .min { distance($0) < distance($1) }
    }
    // Only full-window selection owns persistent labels. Search and grid subsets
    // get their own short codes without overwriting the unfiltered assignments.
    func present(_ candidates: [Hint], in scope: HintScope, preview: Bool = false) {
        if displayedScope != scope { prefix = "" }
        let pending = prefix.isEmpty ? [] : choices
        var seen = Set<Hint.Identity>()
        let items = candidates.filter { seen.insert($0.identity).inserted }
        // Don't turn a pending second keystroke into a one-key click.
        let twoKeys = preview || items.count > Hint.alphabet.count || assigned.first?.count == 2
        guard let keys = labels.assign(items,in:scope,preview:preview,twoKeys:twoKeys) else { return }
        hints = items
        displayedScope = scope
        assigned = keys
        if !pending.isEmpty {
            let current = Dictionary(uniqueKeysWithValues:choices.map { ($0.0,$0.1.identity) })
            if pending.contains(where:{ current[$0.0] != $0.1.identity }) { prefix = "" }
        }
    }

    private var labeled: [(String,Hint)] {
        if grid.history.isEmpty, !assigned.isEmpty {
            if query.isEmpty { return Array(zip(assigned,hints)) }
            var matches = zip(assigned,hints).filter { $0.1.matches(query) }
            // Late arrivals must not renumber search results. Beyond the label
            // limit, matching controls may use keys hidden by the current filter.
            if hints.count > assigned.count {
                let used = Set(matches.map { $0.0 })
                var free = assigned.lazy.filter { !used.contains($0) }.makeIterator()
                for hint in hints.dropFirst(assigned.count) where hint.matches(query) {
                    guard let key = free.next() else { break }
                    matches.append((key,hint))
                }
            }
            return matches
        }
        let items = Array(hints.lazy.filter { self.grid.rect.contains($0.center) && $0.matches(self.query) }.prefix(Hint.limit))
        return items.enumerated().map { (Hint.code($0.offset,total:items.count),$0.element) }
    }

    var choices: [(String,Hint)] {
        labeled.filter { $0.0.hasPrefix(prefix) }
    }

    private var badgeImages = [Badge:NSImage]()

    func drawHints() {
        let entries = labeled
        let items = entries.map { $0.1 }
        let count = prefix.isEmpty ? entries.count : entries.lazy.filter { $0.0.hasPrefix(self.prefix) }.count
        let help = !notice.isEmpty ? notice : preparingWeb ? "웹 접근성 준비 중…    Esc 취소" :
            loading && hints.isEmpty ? "클릭 대상 찾는 중…" :
            !search.isHidden ? "검색 결과  \(items.count)    ↵ 선택    Esc 취소" :
            "\(hover ? "이동" : "클릭")  \(count)    / 검색    ⇧ 우클릭    Space 전환    Esc 닫기"
        let layout = HintLayout(items,bounds:bounds,guideSize:CGSize(width:300,height:26),
                                search:search.isHidden ? .null : search.frame,twoKeys:entries.first?.0.count == 2)
        for (i,rect) in layout.badges.enumerated() {
            let code = entries[i].0
            guard code.hasPrefix(prefix) else { continue }
            let key = Badge(code:code,typed:prefix.count,hover:hover)
            let target = rect.insetBy(dx:-1,dy:-1)
            if badgeImages[key] == nil { badgeImages[key] = key.image(size:target.size) }
            badgeImages[key]?.draw(in:target,from:.zero,operation:.sourceOver,fraction:1,respectFlipped:true,hints:nil)
        }
        label(help,at:CGPoint(x:layout.guide.midX,y:layout.guide.midY),size:11,color:.white)
    }
    func label(_ text: String, at point: CGPoint, size: CGFloat, color: NSColor) {
        let attrs: [NSAttributedString.Key:Any] = [.font:NSFont.systemFont(ofSize:size, weight:.semibold), .foregroundColor:color]
        let s = text as NSString
        let dim = s.size(withAttributes:attrs)
        let box = CGRect(x:point.x-dim.width/2,y:point.y-dim.height/2,width:dim.width,height:dim.height)
        let badge = NSBezierPath(roundedRect:box.insetBy(dx:-max(7,(25-dim.width)/2),dy:-3),xRadius:6,yRadius:6)
        NSColor(srgbRed:0.045,green:0.09,blue:0.12,alpha:0.94).setFill()
        badge.fill()
        NSColor.white.withAlphaComponent(0.23).setStroke()
        badge.lineWidth = 0.75
        badge.stroke()
        s.draw(in:box,withAttributes:attrs)
    }
    override func draw(_ dirtyRect: NSRect) {
        if hintMode { drawHints(); return }
        var display = grid
        let region = grid.rect
        if let snapshot, region.width > 0, region.height > 0, !grid.history.isEmpty {
            let scale = min((bounds.width-100)/region.width, (bounds.height-144)/region.height)
            let w = region.width*scale, h = region.height*scale
            let dest = CGRect(x:bounds.midX-w/2,y:bounds.midY-h/2,width:w,height:h)
            NSColor(white:0.07,alpha:1).setFill()
            bounds.fill()
            let source = CGRect(x:region.minX,y:bounds.height-region.maxY,width:region.width,height:region.height)
            snapshot.draw(in:dest,from:source,operation:.copy,fraction:1,respectFlipped:true,hints:[.interpolation:NSImageInterpolation.none.rawValue])
            display.history = [dest]
        } else {
            let shade = NSBezierPath(rect:bounds)
            shade.appendRect(region.insetBy(dx:-12,dy:-12).intersection(bounds))
            shade.windingRule = .evenOdd
            NSColor.black.withAlphaComponent(0.31).setFill()
            shade.fill()
        }
        if grid.divisible {
            let lines = NSBezierPath(rect:display.rect)
            for c in 1..<grid.count {
                let x = display.cell(0,c).minX
                lines.move(to:CGPoint(x:x,y:display.rect.minY))
                lines.line(to:CGPoint(x:x,y:display.rect.maxY))
            }
            for r in 1..<rows.count {
                let y = display.cell(r,0).minY
                lines.move(to:CGPoint(x:display.rect.minX,y:y))
                lines.line(to:CGPoint(x:display.rect.maxX,y:y))
            }
            lines.lineWidth = 2
            NSColor(srgbRed:0.02,green:0.10,blue:0.13,alpha:0.68).setStroke()
            lines.stroke()
            lines.lineWidth = 0.85
            mint.withAlphaComponent(0.82).setStroke()
            lines.stroke()
            for r in rows.indices {
                for c in 0..<grid.count {
                    let box = display.cell(r,c)
                    if box.height > 58 && box.width > 32 {
                        let dot = NSBezierPath(ovalIn:CGRect(x:box.midX-2.5,y:box.midY-2.5,width:5,height:5))
                        mint.setFill(); dot.fill()
                        NSColor.black.setStroke(); dot.stroke()
                    }
                    if box.width > 32 && box.height > 26 && !(box.height <= 58 && box.contains(display.center)) {
                        label(String(rows[r][c]),at:CGPoint(x:box.minX+min(21,box.width/2),y:box.minY+min(20,box.height/2)),size:15,color:mint)
                    }
                }
            }
        }
        let snapped = snap
        let p = snapped?.center ?? display.center
        if let snapped {
            let ring = NSBezierPath(roundedRect:snapped.frame.insetBy(dx:-2,dy:-2),xRadius:5,yRadius:5)
            NSColor.black.setStroke(); ring.lineWidth = 3; ring.stroke()
            mint.setStroke(); ring.lineWidth = 1.5; ring.stroke()
        }
        let aim = NSBezierPath()
        for d in [-1.0,1.0] {
            aim.move(to:CGPoint(x:p.x+3*d,y:p.y)); aim.line(to:CGPoint(x:p.x+11*d,y:p.y))
            aim.move(to:CGPoint(x:p.x,y:p.y+3*d)); aim.line(to:CGPoint(x:p.x,y:p.y+11*d))
        }
        aim.lineWidth = 4
        NSColor.black.setStroke(); aim.stroke()
        aim.lineWidth = 2
        mint.setStroke(); aim.stroke()
        let keys = grid.history.isEmpty ? "영역 키" : rows.map { String($0.prefix(grid.columns)) }.joined(separator:"  ")
        let zoom = grid.history.isEmpty ? "0 확대" : (snapshot == nil ? "M 확대" : "M 원본")
        let hintKey = grid.history.isEmpty ? "" : "    / 대상"
        let help = grid.divisible ? "\(keys) 좁히기    ⌃+키 바로 클릭    \(zoom)\(hintKey)" : "방향키 미세 조정"
        label(notice.isEmpty ? "\(help)    ↵ 클릭    ⌫ 이전    Esc 닫기" : notice,
              at:CGPoint(x:bounds.midX,y:p.y < 65 ? bounds.height-28 : 50),size:13,color:.white)
    }
}

func quartzPoint(_ p: CGPoint, screen: NSScreen) -> CGPoint {
    CGPoint(x:screen.frame.minX+p.x, y:NSScreen.screens[0].frame.maxY-screen.frame.maxY+p.y)
}

@MainActor final class Controller: NSObject, NSApplicationDelegate, NSTextFieldDelegate {
    let item = NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
    let panel = Overlay(contentRect:.zero,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
    let canvas = Canvas()
    var target: NSScreen?
    var hotKey: EventHotKeyRef?
    var hintHotKey: EventHotKeyRef?
    var shortcut = "⌃⌘G"
    var hintShortcut = "⌃⌘E"
    var search: NSTextField { canvas.search }
    let cache = HintCache()
    var preload: Task<Void,Never>?
    var scan: Task<Void,Never>?
    var hintScope: HintScope?
    var webStartup: (pid: pid_t, start: ContinuousClock.Instant)?
    var columns = UserDefaults.standard.integer(forKey:"columns")
    var capture: Task<Void,Never>?
    var checkedPoint: CGPoint?
    let checking = CommandLine.arguments.contains("--check")

    func applicationDidFinishLaunching(_ notification: Notification) {
        if !(3...5).contains(columns) { columns = 4 }
        panel.animationBehavior = .none
        panel.onHide = { [weak self] in self?.clearSelection() }
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .screenSaver
        panel.collectionBehavior = [.moveToActiveSpace,.fullScreenAuxiliary,.stationary]
        panel.hidesOnDeactivate = false
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.contentView = canvas
        search.placeholderString = "이름 검색 · ↵ 선택 · Esc 취소"
        search.bezelStyle = .roundedBezel
        search.delegate = self
        search.isHidden = true
        canvas.addSubview(search)
        panel.handle = { [weak self] in self?.key($0) }
        let bird = NSImage(named:"YodakaTemplate")
        bird?.isTemplate = true
        bird?.accessibilityDescription = "yodaka"
        item.button?.image = bird ?? NSImage(systemSymbolName:"square.grid.3x3",accessibilityDescription:"yodaka")
        if checking { check(); return }
        if CommandLine.arguments.contains("--permissions") {
            print("Accessibility=\(AXIsProcessTrusted()) PostEvent=\(CGPreflightPostEventAccess()) ScreenCapture=\(CGPreflightScreenCaptureAccess())")
            NSApp.terminate(nil)
            return
        }
        NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(applicationSwitched(_:)),
            name:NSWorkspace.didActivateApplicationNotification,object:nil)
        NSEvent.addGlobalMonitorForEvents(matching:[.flagsChanged,.scrollWheel,.magnify,.smartMagnify,.leftMouseDown,.rightMouseDown,.otherMouseDown]) { [weak self] event in
            guard let self else { return }
            if event.type == .flagsChanged {
                if event.modifierFlags.intersection([.command,.control,.option,.shift]) == [.control,.command] {
                    self.prepareHints()
                }
            } else {
                self.invalidateScreen()
                if event.type == .smartMagnify || event.type == .magnify,
                   let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
                   let point = CGEvent(source:nil)?.location {
                    self.cache.magnified(at:point,pid:pid)
                }
            }
        }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetApplicationEventTarget(), { _,event,context in
            var hotKeyID = EventHotKeyID()
            guard let context, let event,
                  GetEventParameter(event,EventParamName(kEventParamDirectObject),EventParamType(typeEventHotKeyID),
                                    nil,MemoryLayout<EventHotKeyID>.size,nil,&hotKeyID) == noErr,
                  hotKeyID.signature == 0x4B54494C else { return OSStatus(eventNotHandledErr) }
            Unmanaged<Controller>.fromOpaque(context).takeUnretainedValue().toggleMode(hints:hotKeyID.id == 2)
            return noErr
        },1,&spec,Unmanaged.passUnretained(self).toOpaque(),nil)
        if status != noErr || RegisterEventHotKey(UInt32(kVK_ANSI_G),UInt32(controlKey | cmdKey),
            EventHotKeyID(signature:0x4B54494C,id:1),GetApplicationEventTarget(),0,&hotKey) != noErr {
            shortcut = "단축키 등록 실패"
        }
        if status != noErr || RegisterEventHotKey(UInt32(kVK_ANSI_E),UInt32(controlKey | cmdKey),
            EventHotKeyID(signature:0x4B54494C,id:2),GetApplicationEventTarget(),0,&hintHotKey) != noErr {
            hintShortcut = "단축키 등록 실패"
        }
        menu()
        print("yodaka \(shortcut)  \(hintShortcut)")
        fflush(stdout)
    }
    func menu() {
        let m = NSMenu()
        m.addItem(withTitle:"영역 선택    \(shortcut)",action:#selector(toggle),keyEquivalent:"")
        m.addItem(withTitle:"클릭 대상 선택    \(hintShortcut)",action:#selector(toggleHints),keyEquivalent:"")
        m.addItem(withTitle:"클릭 권한 설정…",action:#selector(permission),keyEquivalent:"")
        m.addItem(.separator())
        for n in 3...5 {
            let option = m.addItem(withTitle:"세부 영역  \(n) × 3    " + String(rows[0].prefix(n)),action:#selector(layout(_:)),keyEquivalent:"")
            option.tag = n
            option.state = n == columns ? .on : .off
        }
        m.addItem(.separator())
        m.addItem(withTitle:"yodaka 종료",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        for entry in m.items where entry.keyEquivalent != "q" { entry.target = self }
        item.menu = m
    }
    @objc func layout(_ sender: NSMenuItem) {
        columns = sender.tag
        UserDefaults.standard.set(columns,forKey:"columns")
        menu()
    }
    @objc func permission() {
        if !CGPreflightPostEventAccess() { _ = CGRequestPostEventAccess() }
        NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
    @objc func applicationSwitched(_ notification: Notification) { invalidateScreen() }
    func invalidateScreen() {
        invalidateHints()
        guard panel.isVisible, canvas.loading else { return }
        if canvas.hintMode {
            panel.orderOut(nil)
        } else {
            scan?.cancel()
            canvas.loading = false
            canvas.hints = []
        }
    }
    func invalidateHints() {
        preload?.cancel()
        cache.invalidate()
    }
    func prepareHints() {
        guard !panel.isVisible, AXIsProcessTrusted(), let screen = NSScreen.main,
              let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier, pid != getpid() else { return }
        let frame = CGRect(origin:quartzPoint(.zero,screen:screen),size:screen.frame.size)
        preload?.cancel()
        preload = Task { @MainActor in
            guard let scope = await HintScope.current(pid:pid,screen:frame),
                  !Task.isCancelled, !panel.isVisible else { return }
            _ = cache.load(scope,preload:true)
        }
    }
    func applicationDidChangeScreenParameters(_ notification: Notification) {
        invalidateHints()
        panel.orderOut(nil)
    }
    @objc func toggle() { toggleMode(hints:false) }
    @objc func toggleHints() { toggleMode(hints:true) }
    func toggleMode(hints: Bool) {
        if panel.isVisible && canvas.hintMode == hints { panel.orderOut(nil); return }
        if let screen = panel.isVisible ? target : NSScreen.main { show(screen,hints:hints) }
    }
    func clearSelection() {
        scan?.cancel()
        scan = nil
        hintScope = nil
        canvas.preparingWeb = false
        canvas.loading = false
        canvas.hints = []
        canvas.hintMode = false
        resetSearch()
        resetZoom()
    }
    func show(_ screen: NSScreen, hints: Bool = false) {
        clearSelection()
        target = screen
        panel.setFrame(screen.frame,display:false,animate:false)
        canvas.grid = Grid(bounds:CGRect(origin:.zero,size:screen.frame.size),columns:columns)
        canvas.hintMode = hints
        let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier
        panel.makeKeyAndOrderFront(nil)
        guard !checking else { return }
        guard AXIsProcessTrusted(), let pid, pid != getpid() else {
            if hints { fallback("손쉬운 사용 권한과 활성 창을 확인하세요") }
            return
        }
        let frame = CGRect(origin:quartzPoint(.zero,screen:screen),size:screen.frame.size)
        canvas.loading = true
        scan = Task { @MainActor [self] in
            let scope = await HintScope.current(pid:pid,screen:frame)
            guard !Task.isCancelled else { return }
            var result = [Hint]()
            if let scope {
                if hints, await Hint.requestWebAccessibility(pid) {
                    webStartup = (pid,.now)
                }
                guard !Task.isCancelled else { return }
                if hints, let startup = webStartup, startup.pid == pid {
                    canvas.preparingWeb = true
                    await Hint.waitForWeb(scope,since:startup.start)
                    let current = await HintScope.current(pid:pid,screen:frame)
                    guard !Task.isCancelled else { return }
                    canvas.preparingWeb = false
                    guard current == scope, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else {
                        panel.orderOut(nil)
                        return
                    }
                    webStartup = nil
                    // A preloaded result can contain just the browser toolbar.
                    invalidateHints()
                }
                hintScope = scope
                let work = cache.load(scope,preload:false) { [weak self] batch in
                    guard let self, self.hintScope == scope, self.canvas.loading, self.canvas.hintMode,
                          self.panel.isVisible, self.canvas.grid.history.isEmpty,
                          NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return }
                    self.canvas.present(batch,in:scope,preview:true)
                }
                let scanned = await withTaskCancellationHandler(operation:{ await work.value },onCancel:{ work.cancel() })
                guard !Task.isCancelled else { return }
                guard let scanned, !work.isCancelled else { panel.orderOut(nil); return }
                result = scanned.hints
                if hints, !scanned.pages.isEmpty {
                    if #available(macOS 14, *), CGPreflightScreenCaptureAccess() {
                        canvas.notice = "확대된 본문 확인 중…    Esc 취소"
                        var normal = [AXUIElement]()
                        for (area,page) in scanned.pages {
                            let resolution = await page.resolve(scope)
                            guard !Task.isCancelled else { return }
                            switch resolution {
                            case .normal:
                                cache.resetZoom(area)
                                normal.append(area)
                            case .verified(let verified):
                                cache.remember(area)
                                result += verified
                            case .unknown:
                                break
                            }
                        }
                        if !normal.isEmpty {
                            let fresh = await Hint.scan(scope) { _ in }
                            guard !Task.isCancelled else { return }
                            guard let fresh else { panel.orderOut(nil); return }
                            result += fresh.hints.filter { hint in
                                hint.webArea.map(normal.contains) == true
                            }
                        }
                        canvas.notice = result.count == scanned.hints.count ? "확대 위치 확인 불가 · 격자 ⌃⌘G" : ""
                    } else {
                        if #available(macOS 14, *) {
                            canvas.notice = "확대된 본문은 yodaka 화면 기록 허용 필요"
                            _ = CGRequestScreenCaptureAccess()
                        } else {
                            canvas.notice = "확대된 본문은 macOS 14 이상에서 지원합니다"
                        }
                    }
                }
            }
            if let scope {
                let current = await HintScope.current(pid:pid,screen:frame)
                guard !Task.isCancelled else { return }
                guard current == scope else { panel.orderOut(nil); return }
            }
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else {
                panel.orderOut(nil)
                return
            }
            canvas.loading = false
            if let scope, hints {
                canvas.present(result,in:scope)
            } else {
                canvas.hints = result
            }
            if canvas.hintMode && canvas.choices.isEmpty && canvas.query.isEmpty {
                fallback(canvas.notice.isEmpty ? "인식된 대상 없음 · 격자 선택" : canvas.notice)
            }
        }
    }
    func fallback(_ reason: String) {
        canvas.hintMode = false
        resetSearch()
        canvas.notice = reason
    }
    func resetSearch() {
        if !search.isHidden {
            panel.makeFirstResponder(nil)
            search.isHidden = true
        }
        search.stringValue = ""
        canvas.query = ""
        canvas.prefix = ""
        canvas.hover = false
    }
    func controlTextDidChange(_ obj: Notification) {
        canvas.query = search.stringValue
    }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        if command == #selector(NSResponder.cancelOperation(_:)) {
            resetSearch()
            return true
        }
        if command == #selector(NSResponder.insertNewline(_:)) {
            canvas.query = search.stringValue
            let matches = canvas.choices
            if matches.count == 1, let screen = target {
                finish(screen,moveOnly:canvas.hover,hint:matches[0].1)
            } else if !matches.isEmpty {
                panel.makeFirstResponder(nil)
                search.isHidden = true
            } else {
                NSSound.beep()
            }
            return true
        }
        return false
    }
    func hintKey(_ event: NSEvent, screen: NSScreen) {
        switch event.keyCode {
        case 29,82: // 0 or keypad 0. Recheck the current page if the pinch was missed.
            let areas = Set(canvas.hints.compactMap(\.webArea))
            guard areas.count == 1, let area = areas.first, let scope = hintScope,
                  let url = NSRunningApplication(processIdentifier:scope.pid)?.bundleURL,
                  let browser = Bundle(url:url), Hint.isChromiumBrowser(browser) else { return }
            invalidateHints()
            cache.remember(area)
            show(screen,hints:true)
        case 51:
            if !canvas.prefix.isEmpty { canvas.prefix = "" }
            else if !canvas.query.isEmpty || canvas.hover { resetSearch() }
            else {
                if canvas.loading { canvas.hints = [] }
                canvas.hintMode = false
            }
        case 44:
            canvas.prefix = ""
            search.frame = CGRect(x:canvas.bounds.midX-160,y:38,width:320,height:28)
            search.isHidden = false
            panel.makeFirstResponder(search)
        case 49: canvas.hover.toggle()
        default:
            guard !canvas.hints.isEmpty, let key = Hint.keys[event.keyCode] else { return }
            let typed = canvas.prefix + String(key)
            let choices = canvas.choices
            if let match = choices.first(where:{ $0.0 == typed }) {
                finish(screen,moveOnly:canvas.hover,right:event.modifierFlags.contains(.shift),hint:match.1)
            } else if choices.contains(where:{ $0.0.hasPrefix(typed) }) {
                canvas.prefix = typed
            } else {
                NSSound.beep()
            }
        }
    }
    func resetZoom() {
        capture?.cancel()
        capture = nil
        canvas.snapshot = nil
        canvas.notice = ""
    }
    func zoom(_ screen: NSScreen) {
        if capture != nil || canvas.snapshot != nil { resetZoom(); return }
        guard #available(macOS 14, *) else { canvas.notice = "확대는 macOS 14 이상에서 지원합니다"; return }
        guard CGPreflightScreenCaptureAccess() else {
            canvas.notice = "시스템 설정에서 yodaka 화면 기록 허용 후 다시 시도하세요"
            _ = CGRequestScreenCaptureAccess()
            return
        }
        canvas.notice = "확대 준비 중    0 취소"
        capture = Task { @MainActor in
            defer { if !Task.isCancelled { self.capture = nil } }
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false,onScreenWindowsOnly:true)
                guard !Task.isCancelled else { return }
                let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32
                guard let display = content.displays.first(where: { $0.displayID == id }) else {
                    self.canvas.notice = "화면을 찾을 수 없습니다"; return
                }
                let own = content.applications.filter { $0.processID == getpid() }
                let filter = SCContentFilter(display:display,excludingApplications:own,exceptingWindows:[])
                let config = SCStreamConfiguration()
                config.showsCursor = false
                config.width = Int(screen.frame.width * screen.backingScaleFactor)
                config.height = Int(screen.frame.height * screen.backingScaleFactor)
                let image = try await SCScreenshotManager.captureImage(contentFilter:filter,configuration:config)
                guard !Task.isCancelled else { return }
                self.canvas.snapshot = NSImage(cgImage:image,size:screen.frame.size)
                self.canvas.notice = ""
            } catch {
                if !Task.isCancelled { self.canvas.notice = "확대 실패 · 화면 기록 권한 확인 후 0으로 재시도" }
            }
        }
    }
    func key(_ event: NSEvent) {
        guard let screen = target else { return }
        let code = event.keyCode
        if event.isARepeat && !(123...126).contains(code) { return }
        if canvas.hintMode && code != 53 && code != 48 { hintKey(event,screen:screen); return }
        if capture == nil { canvas.notice = "" }
        let shift = event.modifierFlags.contains(.shift)
        let step: CGFloat = shift ? 10 : 1
        switch code {
        case 53: panel.orderOut(nil)
        case 48:
            let screens = NSScreen.screens
            if let i = screens.firstIndex(of:screen) { show(screens[(i+1)%screens.count],hints:canvas.hintMode) }
        case 44 where !canvas.grid.history.isEmpty:
            if canvas.loading || !canvas.choices.isEmpty {
                resetZoom()
                canvas.hintMode = true
            } else {
                canvas.notice = "이 영역에 인식된 대상 없음 · 격자 선택"
            }
        case 51: _ = canvas.grid.history.popLast()
        case 18,19,20:
            let option = NSMenuItem()
            option.tag = Int(code)-15
            layout(option)
            canvas.grid.columns = columns
        case 123: canvas.grid.move(-step,0)
        case 124: canvas.grid.move(step,0)
        case 125: canvas.grid.move(0,step)
        case 126: canvas.grid.move(0,-step)
        case 29: zoom(screen)
        case 46 where !canvas.grid.history.isEmpty: zoom(screen)
        case 36,76,49:
            finish(screen,moveOnly:code == 49,right:shift,double:event.modifierFlags.contains(.option),hint:canvas.snap)
        default:
            if canvas.grid.select(code), event.modifierFlags.contains(.control) { finish(screen) }
        }
    }
    private func currentWindow() -> Bool {
        guard let scope = hintScope, NSWorkspace.shared.frontmostApplication?.processIdentifier == scope.pid,
              let window = Hint.focusedWindow(scope.pid), CFEqual(window,scope.window) else { return false }
        return Hint.document(window) == scope.document
    }
    func finish(_ screen: NSScreen, moveOnly: Bool = false, right: Bool = false, double: Bool = false, hint: Hint? = nil) {
        let point = quartzPoint(hint?.center ?? canvas.grid.center,screen:screen)
        invalidateHints()
        scan?.cancel()
        canvas.loading = false
        if let proof = hint?.proof, let scope = hintScope, !checking {
            scan = Task { @MainActor in
                let unchanged = await proof.unchanged(scope)
                guard !Task.isCancelled else { return }
                self.perform(point,hint:hint,moveOnly:moveOnly,right:right,double:double,unchanged:unchanged)
            }
            return
        }
        perform(point,hint:hint,moveOnly:moveOnly,right:right,double:double,unchanged:hint?.proof == nil)
    }
    private func perform(_ point: CGPoint, hint: Hint?, moveOnly: Bool, right: Bool, double: Bool, unchanged: Bool) {
        if let hint, !checking {
            switch hint.select(moveOnly:moveOnly,right:right,double:double,
                               current:currentWindow,valid:{ unchanged && hint.stillValid(at:point) },press:Hint.press) {
            case .invalid:
                canvas.hints = []
                fallback("대상이 변경되어 중단했습니다 · \(hintShortcut) 다시 탐색")
                return
            case .failed:
                canvas.hints = []
                fallback("대상을 선택할 수 없습니다 · \(hintShortcut) 다시 탐색")
                return
            case .pressed:
                panel.orderOut(nil)
                return
            case .pointer: break
            }
        }
        panel.orderOut(nil)
        if checking { checkedPoint = point; return }
        if !moveOnly && !CGPreflightPostEventAccess() { permission(); return }
        CGWarpMouseCursorPosition(point)
        if moveOnly { return }
        let count = !right && double ? 2 : 1
        for i in 1...count {
            for type: CGEventType in [right ? .rightMouseDown : .leftMouseDown,right ? .rightMouseUp : .leftMouseUp] {
                let click = CGEvent(mouseEventSource:nil,mouseType:type,mouseCursorPosition:point,mouseButton:right ? .right : .left)
                click?.flags = []
                click?.setIntegerValueField(.mouseEventClickState,value:Int64(i))
                click?.post(tap:.cghidEventTap)
            }
        }
    }
    func check() {
        precondition(NSImage(named:"YodakaTemplate")?.size == NSSize(width:18,height:18))
        precondition(item.button?.image?.isTemplate == true)
        for n in 3...5 {
            var g = Grid(bounds:CGRect(x:0,y:0,width:1920,height:1080),columns:n)
            for (r, last) in [35,41,44].enumerated() {
                precondition(g.select(UInt16(last)))
                precondition(abs(g.rect.maxX - 1920) < 0.001 && g.rect.minY == CGFloat(r*360))
                precondition(g.count == n)
                g.history.removeAll()
            }
            g.select(44)
            precondition(g.rect.maxX == 1920 && g.rect.maxY == 1080)
            g.select(12)
            precondition(g.rect.minY == 720 && g.rect.height == 120)
            g.move(5000,-5000)
            precondition(g.center == CGPoint(x:1919,y:0))
        }
        let screen = NSScreen.screens[0]
        show(screen)
        precondition(panel.isKeyWindow && panel.isVisible && panel.isOnActiveSpace && canvas.bounds == canvas.grid.bounds)
        precondition(quartzPoint(.zero,screen:screen) == .zero)
        func press(_ code: UInt16, _ flags: NSEvent.ModifierFlags = []) {
            panel.sendEvent(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:flags,timestamp:0,windowNumber:panel.windowNumber,context:nil,characters:code == 36 ? "\r" : "",charactersIgnoringModifiers:code == 36 ? "\r" : "",isARepeat:false,keyCode:code)!)
        }
        press(46)
        precondition(canvas.grid.history == [Grid(bounds:canvas.bounds,columns:columns).cell(2,6)])
        press(51)
        precondition(canvas.grid.count == 10)
        precondition(rows.allSatisfy { $0.count == 10 } && Set(codes.flatMap { $0 }).count == 30)
        for code: UInt16 in [33,30,39] { press(code) }
        precondition(canvas.grid.history.isEmpty)
        press(12); press(1)
        precondition(canvas.grid.history.count == 2)
        press(51)
        precondition(canvas.grid.history.count == 1)
        precondition(panel.animationBehavior == .none)
        let cell = canvas.grid.cell(2,1)
        let expected = quartzPoint(CGPoint(x:cell.midX,y:cell.midY),screen:screen)
        let sample = NSImage(size:screen.frame.size)
        sample.lockFocus()
        NSColor.blue.setFill()
        canvas.bounds.fill()
        NSColor.red.setFill()
        let h = canvas.bounds.height
        CGRect(x:0,y:h*5/6,width:canvas.bounds.width,height:h/6).fill()
        sample.unlockFocus()
        canvas.snapshot = sample
        let bitmap = canvas.bitmapImageRepForCachingDisplay(in:canvas.bounds)!
        canvas.cacheDisplay(in:canvas.bounds,to:bitmap)
        let top = bitmap.colorAt(x:bitmap.pixelsWide*47/100,y:bitmap.pixelsHigh*40/100)!.usingColorSpace(.sRGB)!
        let bottom = bitmap.colorAt(x:bitmap.pixelsWide*47/100,y:bitmap.pixelsHigh*60/100)!.usingColorSpace(.sRGB)!
        precondition(top.redComponent > 0.9 && bottom.blueComponent > 0.9)
        press(7,.control)
        precondition(!panel.isVisible && checkedPoint == expected && canvas.snapshot == nil)
        show(screen)
        press(12); press(7,.shift)
        precondition(panel.isVisible)
        press(36)
        precondition(!panel.isVisible && checkedPoint == expected)
        toggle()
        precondition(panel.isOnActiveSpace && panel.isVisible)
        press(53)
        precondition(!panel.isVisible)
        let element = AXUIElementCreateSystemWide()
        func sampleHint(_ x: CGFloat,_ y: CGFloat,_ title: String) -> Hint {
            Hint(element:element,frame:CGRect(x:x-10,y:y-8,width:20,height:16),title:title)
        }
        for role in ["AXLink","AXButton","AXCheckBox","AXPopUpButton","AXTextField"] {
            precondition(Hint.webControl(role))
        }
        for role in ["AXRow","AXStaticText","AXGroup","AXCell"] {
            precondition(!Hint.webControl(role))
        }
        precondition(Hint.webControl("AXRow",subrole:"AXOutlineRow"))
        let start = ContinuousClock.now
        var retry = Hint.WebRetry(start:start)
        precondition(retry.due == start + .milliseconds(2))
        precondition(retry.retryAfterMiss() && retry.due == start + .milliseconds(4))
        precondition(retry.retryAfterMiss() && retry.due == start + .milliseconds(10))
        precondition(!retry.retryAfterMiss())
        var groupRetry = Hint.WebRetry(groupStart:start)
        precondition(groupRetry.due == start + .milliseconds(2))
        precondition(groupRetry.retryAfterMiss() && groupRetry.due == start + .milliseconds(7))
        precondition(groupRetry.retryAfterMiss() && groupRetry.due == start + .milliseconds(20))
        precondition(!groupRetry.retryAfterMiss())
        let row = Hint(element:element,frame:CGRect(x:20,y:30,width:200,height:30),title:"file",webRole:"AXRow")
        let link = Hint(element:element,frame:CGRect(x:40,y:32,width:40,height:20),title:"file",webRole:"AXLink")
        precondition(Hint.unique([row]).count == 1)
        let targets = Hint.unique([row,link,link])
        precondition(targets.count == 1 && targets[0].webRole == "AXLink")
        for count in [1,Hint.alphabet.count,Hint.alphabet.count+1,Hint.limit] {
            let labels = (0..<count).map { Hint.code($0,total:count) }
            precondition(Set(labels).count == count && labels.allSatisfy { $0.count == labels[0].count })
            precondition(labels.joined().allSatisfy { Hint.keys.values.contains($0) && $0 != "/" })
        }
        show(screen,hints:true)
        precondition(Hint.isCandidate(role:kAXGroupRole,semantic:false,press:true))
        precondition(!Hint.isCandidate(role:kAXGroupRole,semantic:false,press:false))
        precondition(!Hint.isCandidate(role:kAXStaticTextRole,semantic:false,press:true))
        let channel = Hint(element:element,frame:row.frame.insetBy(dx:7,dy:0),title:"channel",isPressGroup:true)
        let sidebar = Hint.unique([row,channel])
        precondition(sidebar.count == 1 && sidebar[0].isPressGroup && sidebar[0].usesPress)
        precondition(Hint.unique([row,channel],keeping:[channel]).count == 1)
        let newTab = Hint(element:element,frame:row.frame,title:"+",tabBar:element)
        precondition(newTab.usesPress && !newTab.isTab && !link.usesPress)
        let scope = HintScope(pid:getpid(),screen:screen.frame,window:element)
        let warm = cache.load(scope,preload:true)
        precondition(cache.load(scope,preload:false) == warm)
        precondition(!Hint.isChromiumBrowser(Bundle.main))
        invalidateHints()
        let web = cache.load(scope,preload:false)
        precondition(web != warm && cache.load(scope,preload:false) == web)
        web.cancel()
        let other = HintScope(pid:getpid(),screen:screen.frame.offsetBy(dx:100,dy:0),window:element)
        let moved = cache.load(other,preload:true)
        precondition(moved != warm)
        invalidateHints()
        precondition(moved.isCancelled && cache.load(other,preload:true) != moved)
        let cancelled = cache.load(scope,preload:false)
        cancelled.cancel()
        precondition(cache.load(scope,preload:true) != cancelled)
        invalidateHints()
        warm.cancel()
        let many = (0..<35).map { sampleHint(CGFloat($0*16+15),150,"Item \($0)") }
        let layoutBounds = CGRect(x:0,y:0,width:900,height:520)
        func layoutBadges(_ hints: [Hint]) -> [CGRect] {
            let result = HintLayout(hints,bounds:layoutBounds,guideSize:CGSize(width:300,height:26),search:.null)
            for (i,box) in result.badges.enumerated() {
                precondition(layoutBounds.contains(box) && !box.intersects(result.guide))
                precondition(!result.badges.prefix(i).contains { $0.intersects(box) })
            }
            return result.badges
        }
        let tabs = (0..<7).map { i in
            Hint(element:element,frame:CGRect(x:6,y:34+i*32,width:224,height:30),title:"Tab",isTab:true)
        }
        let tabBadges = layoutBadges(tabs)
        precondition(zip(tabs,tabBadges).allSatisfy { $0.frame.origin == $1.origin })
        let wideLink = Hint(element:element,frame:CGRect(x:246,y:90,width:580,height:62),title:"Link",webRole:"AXLink")
        let edge = Hint(element:element,frame:CGRect(x:892,y:514,width:8,height:6),title:"Edge")
        let pair = layoutBadges([edge,wideLink])
        precondition(pair[1].origin == wideLink.frame.origin && pair[0].intersects(edge.frame))
        let strip: [Hint] = (0..<12).map { (i: Int) in
            let x = CGFloat(60 + i * 42)
            return sampleHint(x,CGFloat(65 + i % 3),"Menu")
        }
        let badges = layoutBadges(strip)
        precondition(badges.allSatisfy { $0.midY == badges[0].midY })
        precondition(zip(strip,badges).allSatisfy { $0.frame.minX == $1.minX && abs($0.frame.minY-$1.minY) <= 2 })
        precondition(layoutBadges(many).count == many.count)
        print("Top-left hints, sidebar, screen edge and dense layout OK")
        checkHintLabels()
        checkZoomPage()
        let first = Array(many.prefix(Hint.alphabet.count+1))
        let beforeRemoval = checkedPoint
        canvas.present(first,in:other,preview:true)
        press(1)
        precondition(canvas.prefix == "S")
        canvas.present(Array(first.dropLast()),in:other)
        precondition(canvas.prefix.isEmpty)
        press(0)
        precondition(panel.isVisible && checkedPoint == beforeRemoval && canvas.prefix == "A")
        press(53)
        show(screen,hints:true)
        canvas.loading = true
        canvas.present(first,in:scope,preview:true)
        press(0); press(1)
        precondition(!panel.isVisible && checkedPoint == first[1].center && !canvas.loading)
        show(screen,hints:true)
        canvas.loading = true
        canvas.present(first,in:scope,preview:true)
        precondition(canvas.choices[0].0 == "AA")
        press(0)
        let above = sampleHint(300,70,"Later")
        canvas.present(Hint.unique([above] + many,keeping:first),in:scope)
        canvas.loading = false
        precondition(canvas.hints.count == many.count+1 && canvas.hints[first.count].title == "Later")
        precondition(canvas.choices[1].1.title == many[1].title)
        precondition(layoutBadges(canvas.hints)[first.count].midY < 100)
        canvas.present(many,in:scope)
        precondition(canvas.prefix == "A" && canvas.choices.count == Hint.alphabet.count)
        precondition(canvas.choices[1].0 == "AS" && canvas.choices.allSatisfy { $0.0.hasPrefix("A") })
        press(51)
        precondition(canvas.prefix.isEmpty)
        press(49)
        precondition(canvas.hover)
        press(1); press(0)
        precondition(!panel.isVisible && checkedPoint == many[Hint.alphabet.count].center)
        precondition(!canvas.hover && canvas.hints.isEmpty)
        show(screen)
        press(12)
        let point = canvas.grid.center
        let save = sampleHint(point.x+6,point.y,"저장")
        let outside = sampleHint(canvas.bounds.midX,canvas.bounds.midY,"Save As")
        canvas.hints = [outside,save]
        precondition(canvas.snap?.center == save.center)
        press(124)
        precondition(canvas.snap == nil)
        press(51); press(44)
        precondition(canvas.hintMode && canvas.choices.count == 1)
        press(51)
        precondition(!canvas.hintMode && canvas.grid.history.count == 1)
        press(36)
        precondition(checkedPoint == save.center)
        show(screen,hints:true)
        canvas.hints = [save,outside]
        press(44)
        precondition(!search.isHidden && search.currentEditor() != nil)
        search.stringValue = "저장"
        controlTextDidChange(Notification(name:NSControl.textDidChangeNotification))
        precondition(canvas.choices.count == 1 && canvas.choices[0].1.center == save.center)
        press(36)
        precondition(!panel.isVisible && checkedPoint == save.center && search.stringValue.isEmpty)
        show(screen,hints:true)
        canvas.hints = many
        press(44)
        search.stringValue = "ITEM"
        press(36)
        precondition(panel.isVisible && search.isHidden && canvas.choices.count == many.count)
        press(0); press(1,.shift)
        precondition(!panel.isVisible && checkedPoint == many[1].center)
        show(screen,hints:true)
        fallback("대상 없음")
        precondition(!canvas.hintMode && canvas.grid.history.isEmpty)
        press(44)
        precondition(canvas.grid.rect.maxX == canvas.bounds.maxX)
        press(53)
        print("Hints, filtering, scoped selection, snap and fallback OK")
        print("Grid, display and panel keys OK")
        NSApp.terminate(nil)
    }
}

#if SCAN_TESTS
await checkScan()
#else
let app = NSApplication.shared
let controller = MainActor.assumeIsolated { Controller() }
app.delegate = controller
app.run()
#endif
