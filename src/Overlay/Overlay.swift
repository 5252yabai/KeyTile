import AppKit

private let gold = NSColor(srgbRed:1,green:0.84,blue:0.24,alpha:1)

final class Overlay: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    var openSettings: (() -> Void)?
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.keyCode == 43, event.modifierFlags.intersection([.command,.control,.option,.shift]) == .command {
            openSettings?()
            return true
        }
        return super.performKeyEquivalent(with:event)
    }
    var handle: ((NSEvent) -> Void)?
    override func keyDown(with event: NSEvent) { handle?(event) }
    var releaseKey: ((UInt16) -> Void)?
    override func keyUp(with event: NSEvent) { releaseKey?(event.keyCode) }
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
struct Badge {
    let code: String
    let typed: Int
    let hover: Bool

    func image(size: CGSize) -> NSImage {
        let ink = NSColor(srgbRed:0.045,green:0.065,blue:0.12,alpha:1)
        let light = hover ? NSColor(srgbRed:0.75,green:0.98,blue:1,alpha:1)
                          : NSColor(srgbRed:1,green:0.98,blue:0.61,alpha:1)
        let tint = hover ? NSColor(srgbRed:0.34,green:0.85,blue:1,alpha:1)
                         : gold
        let font = NSFont.monospacedSystemFont(ofSize:11.5,weight:.bold)
        let image = NSImage(size:size,flipped:true) { bounds in
            let rect = bounds.insetBy(dx:1,dy:1)
            let path = NSBezierPath(roundedRect:rect,xRadius:4,yRadius:4)
            let gradient = NSGradient(starting:light,ending:tint)!
            gradient.draw(in:path,angle:90)
            ink.withAlphaComponent(0.78).setStroke()
            path.lineWidth = 0.85
            path.stroke()
            let rim = NSBezierPath(roundedRect:rect.insetBy(dx:0.75,dy:0.75),xRadius:3.25,yRadius:3.25)
            NSColor.white.withAlphaComponent(0.62).setStroke()
            rim.lineWidth = 0.5
            rim.stroke()
            let content = rect.insetBy(dx:2,dy:0)
            let cellWidth = content.width/CGFloat(code.count)
            for (index,key) in code.enumerated() {
                let typed = index < self.typed
                let cell = CGRect(x:content.minX+CGFloat(index)*cellWidth,y:rect.minY,width:cellWidth,height:rect.height)
                if typed {
                    ink.withAlphaComponent(0.93).setFill()
                    NSBezierPath(roundedRect:cell.insetBy(dx:-0.25,dy:1.25),xRadius:2.5,yRadius:2.5).fill()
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

final class BadgeCache {
    private let images = NSCache<NSString,CGImage>()

    init() {
        images.totalCostLimit = 8 * 1024 * 1024
    }

    func draw(_ badge: Badge, in rect: CGRect) {
        guard let graphics = NSGraphicsContext.current else { return }
        let context = graphics.cgContext
        let scale = abs(context.ctm.a)
        let key = "\(scale):\(badge.code):\(badge.typed):\(badge.hover)" as NSString
        let image: CGImage
        if let cached = images.object(forKey:key) {
            image = cached
        } else {
            let artwork = badge.image(size:rect.size)
            var proposed = rect
            guard let bitmap = artwork.cgImage(forProposedRect:&proposed,context:graphics,hints:nil) else {
                artwork.draw(in:rect,from:.zero,operation:.sourceOver,fraction:1,respectFlipped:true,hints:nil)
                return
            }
            images.setObject(bitmap,forKey:key,cost:bitmap.bytesPerRow * bitmap.height)
            image = bitmap
        }
        context.saveGState()
        context.translateBy(x:rect.minX,y:rect.maxY)
        context.scaleBy(x:1,y:-1)
        context.draw(image,in:CGRect(origin:.zero,size:rect.size))
        context.restoreGState()
    }
}

struct ScrollDisplay {
    var frame: CGRect?
    var point: CGPoint?
    var index = 0
    var count = 0
}

final class Canvas: NSView {
    override var isFlipped: Bool { true }
    private let guideContent = ShortcutGuideView()
    private var badges = [(String,CGRect)]()

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil, guideContent.superview == nil else { return }
        addSubview(guideContent)
        needsLayout = true
    }

    private func updateHints() {
        needsLayout = true
        needsDisplay = true
    }

    var grid = Grid(bounds:.zero) { didSet { updateHints() } }
    var snapshot: NSImage? { didSet { needsDisplay = true } }
    var notice = "" { didSet { updateHints() } }
    private var labels = HintLabels()
    private var displayedScope: HintScope?
    private var assigned = [String]()
    var hints = [Hint]() { didSet { displayedScope = nil; assigned = []; updateHints() } }
    var scroll: ScrollDisplay? { didSet { updateHints() } }
    var hintMode = false {
        didSet {
            if !hintMode {
                showsDetails = false
                guideContent.reset()
            }
            updateHints()
        }
    }
    private(set) var showsDetails = false { didSet { updateHints() } }

    private var animateHelp = false
    func toggleHelp() {
        animateHelp = true
        showsDetails.toggle()
        layoutSubtreeIfNeeded()
    }
    var prefix = "" { didSet { needsDisplay = true } }
    var hover = false { didSet { updateHints() } }
    var loading = false { didSet { updateHints() } }
    var snap: Hint? {
        guard !grid.history.isEmpty, grid.divisible, snapshot == nil, !hintMode else { return nil }
        let center = grid.center
        func distance(_ hint: Hint) -> CGFloat { hypot(hint.center.x-center.x,hint.center.y-center.y) }
        return hints.filter { grid.rect.contains($0.center) && distance($0) <= 12 }
            .min { distance($0) < distance($1) }
    }
    // Grid subsets use short codes without overwriting the window assignments.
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
            return Array(zip(assigned,hints))
        }
        let items = Array(hints.lazy.filter { self.grid.rect.contains($0.center) }.prefix(Hint.limit))
        return items.enumerated().map { (Hint.code($0.offset,total:items.count),$0.element) }
    }

    var choices: [(String,Hint)] {
        labeled.filter { $0.0.hasPrefix(prefix) }
    }

    private let badgeImages = BadgeCache()

    private var helpShortcuts: [(String,String)] {
        if let scroll {
            var actions = [("J","↓"),("K","↑")]
            if scroll.count > 1 { actions.append(("Tab","\(scroll.index+1)/\(scroll.count)")) }
            if scroll.frame != nil { actions.append(("D/U","반 화면")) }
            return actions + [("gg","맨 위"),("⇧G","맨 아래")]
        }
        var actions = [("",hover ? "라벨 입력으로 포인터 이동" : "라벨 입력으로 클릭")]
        if !hover { actions.append(("⇧","우클릭")) }
        actions += [("Space",hover ? "클릭" : "이동"),("⌫","되돌리기")]
        if NSScreen.screens.count > 1 { actions.append(("Tab","다음 화면")) }
        return actions
    }

    override func layout() {
        super.layout()
        badges = []
        let animate = animateHelp
        animateHelp = false
        guard scroll != nil || hintMode else {
            guideContent.reset()
            return
        }
        let mode: ShortcutGuide.Mode = scroll != nil ? .scroll : hover ? .move : .click
        let guide = ShortcutGuide(mode:mode,notice:notice,shortcuts:showsDetails ? helpShortcuts : [],
                                  onGlass:guideContent.onGlass)
        let frame: CGRect
        if let scroll {
            // A manual target must stay clear of the whole bar even before expansion.
            var clearance = guide.size
            if scroll.point != nil && !showsDetails {
                clearance = ShortcutGuide(mode:mode,notice:notice,shortcuts:helpShortcuts,
                                          onGlass:guideContent.onGlass).size
            }
            let anchor = HintLayout.guideFrame(in:bounds,size:clearance,avoiding:scroll.point)
            frame = CGRect(x:(bounds.midX-guide.size.width/2).rounded(),y:anchor.minY,
                           width:guide.size.width,height:guide.size.height)
        } else {
            let entries = labeled
            let layout = HintLayout(entries.map { $0.1 },bounds:bounds,guideSize:guide.size,
                                    twoKeys:entries.first?.0.count == 2,compactWidth:guide.compactWidth)
            badges = entries.indices.map { (entries[$0].0,layout.badges[$0]) }
            frame = layout.guide
        }
        let searching = scroll.map { $0.count == 0 } ?? (loading && hints.isEmpty)
        guideContent.show(guide,at:frame,searching:searching && notice.isEmpty,animated:animate)
    }

    private func drawHints() {
        for (code,rect) in badges where code.hasPrefix(prefix) {
            let key = Badge(code:code,typed:prefix.count,hover:hover)
            badgeImages.draw(key,in:rect.insetBy(dx:-1,dy:-1))
        }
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
    private func drawScroll(_ scroll: ScrollDisplay) {
        if let frame = scroll.frame {
            let outline = NSBezierPath(roundedRect:frame.insetBy(dx:2,dy:2),xRadius:7,yRadius:7)
            NSColor.black.withAlphaComponent(0.65).setStroke()
            outline.lineWidth = 3
            outline.stroke()
            gold.setStroke()
            outline.lineWidth = 1.5
            outline.stroke()
        }
        if let point = scroll.point { drawCrosshair(point) }
    }

    override func draw(_ dirtyRect: NSRect) {
        if let scroll { drawScroll(scroll); return }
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
            gold.withAlphaComponent(0.82).setStroke()
            lines.stroke()
            for r in rows.indices {
                for c in 0..<grid.count {
                    let box = display.cell(r,c)
                    if box.height > 58 && box.width > 32 {
                        let dot = NSBezierPath(ovalIn:CGRect(x:box.midX-2.5,y:box.midY-2.5,width:5,height:5))
                        gold.setFill(); dot.fill()
                        NSColor.black.setStroke(); dot.stroke()
                    }
                    if box.width > 32 && box.height > 26 && !(box.height <= 58 && box.contains(display.center)) {
                        label(String(rows[r][c]),at:CGPoint(x:box.minX+min(21,box.width/2),y:box.minY+min(20,box.height/2)),size:15,color:gold)
                    }
                }
            }
        }
        let snapped = snap
        let p = snapped?.center ?? display.center
        if let snapped {
            let ring = NSBezierPath(roundedRect:snapped.frame.insetBy(dx:-2,dy:-2),xRadius:5,yRadius:5)
            NSColor.black.setStroke(); ring.lineWidth = 3; ring.stroke()
            gold.setStroke(); ring.lineWidth = 1.5; ring.stroke()
        }
        drawCrosshair(p)
        var shortcuts = [(String,String)]()
        if !notice.isEmpty {
            shortcuts.append(("",notice))
        } else if grid.divisible {
            let first = grid.history.isEmpty
            shortcuts.append((first ? "0" : "M",snapshot == nil ? "확대" : "원본"))
            if !first { shortcuts.append(("/","대상")) }
        } else {
            shortcuts.append(("↑↓←→","미세 조정"))
        }
        shortcuts.append(("↵","클릭"))
        if !grid.history.isEmpty { shortcuts.append(("⌫","이전")) }
        shortcuts.append(("Esc","닫기"))
        let guide = ShortcutGuide(shortcuts)
        guide.draw(in:CGRect(origin:CGPoint(x:bounds.midX-guide.size.width/2,
                                            y:p.y < 65 ? bounds.height-guide.size.height-12 : 16),size:guide.size))
    }

    private func drawCrosshair(_ p: CGPoint) {
        let aim = NSBezierPath()
        for d in [-1.0,1.0] {
            aim.move(to:CGPoint(x:p.x+3*d,y:p.y)); aim.line(to:CGPoint(x:p.x+11*d,y:p.y))
            aim.move(to:CGPoint(x:p.x,y:p.y+3*d)); aim.line(to:CGPoint(x:p.x,y:p.y+11*d))
        }
        aim.lineWidth = 4
        NSColor.black.setStroke(); aim.stroke()
        aim.lineWidth = 2
        gold.setStroke(); aim.stroke()
    }
}
