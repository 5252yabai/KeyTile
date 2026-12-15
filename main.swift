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

final class Canvas: NSView {
    override var isFlipped: Bool { true }
    var grid = Grid(bounds:.zero, columns:4) { didSet { needsDisplay = true } }
    var snapshot: NSImage? { didSet { needsDisplay = true } }
    var notice = "" { didSet { needsDisplay = true } }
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
        let p = display.center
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
        let help = grid.divisible ? "\(keys) 좁히기    ⌃+키 바로 클릭    \(zoom)" : "방향키 미세 조정"
        label(notice.isEmpty ? "\(help)    ↵ 클릭    ⌫ 이전    Esc 닫기" : notice,
              at:CGPoint(x:bounds.midX,y:p.y < 65 ? bounds.height-28 : 50),size:13,color:.white)
    }
}

func quartzPoint(_ p: CGPoint, screen: NSScreen) -> CGPoint {
    CGPoint(x:screen.frame.minX+p.x, y:NSScreen.screens[0].frame.maxY-screen.frame.maxY+p.y)
}

final class Controller: NSObject, NSApplicationDelegate {
    let item = NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
    let panel = Overlay(contentRect:.zero,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
    let canvas = Canvas()
    var target: NSScreen?
    var hotKey: EventHotKeyRef?
    var shortcut = "⌃⌘G"
    var columns = UserDefaults.standard.integer(forKey:"columns")
    var capture: Task<Void,Never>?
    var checkedPoint: CGPoint?
    let checking = CommandLine.arguments.contains("--check")

    func applicationDidFinishLaunching(_ notification: Notification) {
        if !(3...5).contains(columns) { columns = 4 }
        panel.animationBehavior = .none
        panel.onHide = { [weak self] in self?.resetZoom() }
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .screenSaver
        panel.collectionBehavior = [.moveToActiveSpace,.fullScreenAuxiliary,.stationary]
        panel.hidesOnDeactivate = false
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.contentView = canvas
        panel.handle = { [weak self] in self?.key($0) }
        if checking { check(); return }
        if CommandLine.arguments.contains("--permissions") {
            print("Accessibility=\(AXIsProcessTrusted()) PostEvent=\(CGPreflightPostEventAccess()) ScreenCapture=\(CGPreflightScreenCaptureAccess())")
            NSApp.terminate(nil)
            return
        }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetApplicationEventTarget(), { _,_,context in
            guard let context else { return OSStatus(eventNotHandledErr) }
            Unmanaged<Controller>.fromOpaque(context).takeUnretainedValue().toggle()
            return noErr
        },1,&spec,Unmanaged.passUnretained(self).toOpaque(),nil)
        if status != noErr || RegisterEventHotKey(UInt32(kVK_ANSI_G),UInt32(controlKey | cmdKey),
            EventHotKeyID(signature:0x4B54494C,id:1),GetApplicationEventTarget(),0,&hotKey) != noErr {
            shortcut = "단축키 등록 실패"
        }
        item.button?.image = NSImage(systemSymbolName:"square.grid.3x3",accessibilityDescription:"KeyTile") ?? NSImage(systemSymbolName:"grid",accessibilityDescription:"KeyTile")
        menu()
        print("KeyTile \(shortcut)")
        fflush(stdout)
    }
    func menu() {
        let m = NSMenu()
        m.addItem(withTitle:"영역 선택    \(shortcut)",action:#selector(toggle),keyEquivalent:"")
        m.addItem(withTitle:"클릭 권한 설정…",action:#selector(permission),keyEquivalent:"")
        m.addItem(.separator())
        for n in 3...5 {
            let option = m.addItem(withTitle:"세부 영역  \(n) × 3    " + String(rows[0].prefix(n)),action:#selector(layout(_:)),keyEquivalent:"")
            option.tag = n
            option.state = n == columns ? .on : .off
        }
        m.addItem(.separator())
        m.addItem(withTitle:"KeyTile 종료",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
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
    func applicationDidChangeScreenParameters(_ notification: Notification) { panel.orderOut(nil) }
    @objc func toggle() {
        if panel.isVisible { panel.orderOut(nil); return }
        if let screen = NSScreen.main { show(screen) }
    }
    func show(_ screen: NSScreen) {
        resetZoom()
        target = screen
        panel.setFrame(screen.frame,display:false,animate:false)
        canvas.grid = Grid(bounds:CGRect(origin:.zero,size:screen.frame.size),columns:columns)
        panel.makeKeyAndOrderFront(nil)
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
            canvas.notice = "시스템 설정에서 KeyTile 화면 기록 허용 후 다시 시도하세요"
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
        let shift = event.modifierFlags.contains(.shift)
        let step: CGFloat = shift ? 10 : 1
        switch code {
        case 53: panel.orderOut(nil)
        case 48:
            let screens = NSScreen.screens
            if let i = screens.firstIndex(of:screen) { show(screens[(i+1)%screens.count]) }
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
            finish(screen,moveOnly:code == 49,right:shift,double:event.modifierFlags.contains(.option))
        default:
            if canvas.grid.select(code), event.modifierFlags.contains(.control) { finish(screen) }
        }
    }
    func finish(_ screen: NSScreen, moveOnly: Bool = false, right: Bool = false, double: Bool = false) {
        let point = quartzPoint(canvas.grid.center,screen:screen)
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
            panel.sendEvent(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:flags,timestamp:0,windowNumber:panel.windowNumber,context:nil,characters:"",charactersIgnoringModifiers:"",isARepeat:false,keyCode:code)!)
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
        print("Grid, display and panel keys OK")
        NSApp.terminate(nil)
    }
}

let app = NSApplication.shared
let controller = Controller()
app.delegate = controller
app.run()
