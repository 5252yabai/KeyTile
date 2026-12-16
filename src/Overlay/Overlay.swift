import AppKit

private let mint = NSColor(srgbRed: 0.32, green: 1, blue: 0.81, alpha: 1)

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
