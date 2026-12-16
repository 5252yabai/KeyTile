import AppKit
import QuartzCore

struct ShortcutGuide {
    enum Mode: String {
        case click = "클릭", move = "이동", scroll = "스크롤"

        var symbol: String {
            switch self {
            case .click: "cursorarrow.click"
            case .move: "cursorarrow"
            case .scroll: "arrow.up.arrow.down"
            }
        }
    }

    private struct Item {
        let key: NSAttributedString
        let action: NSAttributedString
        var capWidth: CGFloat { key.length == 0 ? 0 : max(19,ceil(key.size().width)+10) }
        var width: CGFloat { capWidth + (key.length > 0 && action.length > 0 ? 5 : 0) + ceil(action.size().width) }
    }

    private struct Row {
        let items: [Item]
        let gap: CGFloat
        var width: CGFloat { items.reduce(0) { $0 + $1.width } + gap * CGFloat(max(0,items.count-1)) }
    }

    private let main: Row
    private let details: Row
    var expanded: Bool { !details.items.isEmpty }
    private let mode: Mode?
    private let title: NSAttributedString
    private let onGlass: Bool
    private static let glassInk = NSColor(name:nil) { appearance in
        appearance.bestMatch(from:[.aqua,.darkAqua]) == .darkAqua ? .white : .black
    }
    private let ink: NSColor
    let size: CGSize
    let compactWidth: CGFloat

    init(mode: Mode, notice: String, shortcuts: [(String,String)] = [], onGlass: Bool) {
        let actions = notice.isEmpty ? [("?","도움말"),("Esc","닫기")] : [("",notice),("Esc","닫기")]
        self.init(actions,onGlass:onGlass,mode:mode,shortcuts:notice.isEmpty ? shortcuts : [])
    }

    init(_ actions: [(String,String)], onGlass: Bool = false, mode: Mode? = nil,
         shortcuts: [(String,String)] = []) {
        self.onGlass = onGlass
        self.mode = mode
        let ink: NSColor = onGlass ? Self.glassInk : .white
        self.ink = ink
        title = NSAttributedString(string:mode?.rawValue ?? "",attributes:[
            .font:NSFont.systemFont(ofSize:12,weight:.semibold),.foregroundColor:ink])
        func row(_ pairs: [(String,String)], gap: CGFloat = 14) -> Row {
            Row(items:pairs.map { key,action in
                let cap = NSAttributedString(string:key,attributes:[
                    .font:NSFont.systemFont(ofSize:key.count > 1 ? 10.5 : 12,weight:.semibold),
                    .foregroundColor:ink])
                let text = NSAttributedString(string:action,attributes:[
                    .font:NSFont.systemFont(ofSize:action == "↑" || action == "↓" ? 14 : 11.5,weight:.medium),
                    .foregroundColor:ink])
                return Item(key:cap,action:text)
            },gap:gap)
        }
        main = row(actions)
        details = row(shortcuts,gap:12)
        // The mode icon, title gap and divider occupy 50pt before the shortcuts.
        let header = mode == nil ? 0 : 50 + ceil(title.size().width)
        compactWidth = header + main.width + 24
        size = CGSize(width:compactWidth + (shortcuts.isEmpty ? 0 : details.width+24),
                      height:mode == nil ? 30 : 36)
    }

    private var radius: CGFloat { mode == nil ? (onGlass ? 15 : 11) : 18 }

    private func draw(_ row: Row, at x: CGFloat, y: CGFloat, highlightFirst: Bool = false) {
        var x = x
        for (index,item) in row.items.enumerated() {
            if item.capWidth > 0 {
                let cap = CGRect(x:x,y:y-9.5,width:item.capWidth,height:19)
                let shape = NSBezierPath(roundedRect:cap,xRadius:5,yRadius:5)
                let active = highlightFirst && index == 0
                ink.withAlphaComponent(active ? 0.2 : 0.075).setFill()
                shape.fill()
                ink.withAlphaComponent(active ? 0.55 : 0.24).setStroke()
                shape.lineWidth = 0.65
                shape.stroke()
                let size = item.key.size()
                item.key.draw(at:CGPoint(x:cap.midX-size.width/2,y:y-size.height/2))
            }
            let size = item.action.size()
            item.action.draw(at:CGPoint(x:x+item.width-ceil(size.width),y:y-size.height/2))
            x += item.width + row.gap
        }
    }

    private func drawMode(_ mode: Mode, at x: CGFloat, y: CGFloat, busy: Bool) {
        title.draw(at:CGPoint(x:x+26,y:y-title.size().height/2))
        guard !busy else { return }
        let disc = CGRect(x:x,y:y-10,width:20,height:20)
        let color = mode == .move ? NSColor(srgbRed:0.4,green:0.87,blue:1,alpha:1)
                                  : NSColor(srgbRed:1,green:0.84,blue:0.24,alpha:1)
        color.setFill()
        NSBezierPath(ovalIn:disc).fill()
        let configuration = NSImage.SymbolConfiguration(pointSize:11,weight:.bold)
            .applying(.init(paletteColors:[NSColor(white:0.08,alpha:1)]))
        if let icon = NSImage(systemSymbolName:mode.symbol,accessibilityDescription:nil)?
            .withSymbolConfiguration(configuration) {
            let size = icon.size
            icon.draw(in:CGRect(x:disc.midX-size.width/2,y:disc.midY-size.height/2,width:size.width,height:size.height),
                      from:.zero,operation:.sourceOver,fraction:1,respectFlipped:true,hints:nil)
        }
    }

    func draw(in rect: CGRect, busy: Bool = false) {
        let workspace = NSWorkspace.shared
        let solid = workspace.accessibilityDisplayShouldReduceTransparency || workspace.accessibilityDisplayShouldIncreaseContrast
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        if onGlass && !solid {
            let body = NSBezierPath(roundedRect:rect.insetBy(dx:1,dy:1),xRadius:radius-1,yRadius:radius-1)
            let dark = NSAppearance.currentDrawing().bestMatch(from:[.aqua,.darkAqua]) == .darkAqua
            let tint: NSColor = dark ? .black : .white
            NSGradient(starting:tint.withAlphaComponent(dark ? 0.52 : 0.44),
                       ending:tint.withAlphaComponent(dark ? 0.62 : 0.29))?.draw(in:body,angle:90)
            if !dark {
                NSColor.black.withAlphaComponent(0.16).setStroke()
                body.lineWidth = 1.8
                body.stroke()
            }
            NSColor.white.withAlphaComponent(dark ? 0.4 : 0.92).setStroke()
            body.lineWidth = 0.8
            body.stroke()
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.textBackgroundColor.withAlphaComponent(0.5)
            shadow.shadowOffset = CGSize(width:0,height:-0.5)
            shadow.shadowBlurRadius = 1.25
            shadow.set()
        } else {
            let body = NSBezierPath(roundedRect:rect,xRadius:radius,yRadius:radius)
            let background = onGlass ? NSColor.textBackgroundColor : NSColor(srgbRed:0.06,green:0.08,blue:0.14,alpha:solid ? 1 : 0.88)
            background.setFill()
            body.fill()
            ink.withAlphaComponent(0.32).setStroke()
            body.lineWidth = 0.75
            body.stroke()
        }
        guard let mode else {
            draw(main,at:rect.midX-main.width/2,y:rect.midY)
            return
        }
        let start = rect.minX+12
        let divider = start+26+ceil(title.size().width)+12
        let controls = rect.maxX-12-main.width
        drawMode(mode,at:start,y:rect.midY,busy:busy)
        ink.withAlphaComponent(0.19).setFill()
        CGRect(x:divider,y:rect.midY-7,width:0.75,height:14).fill()
        draw(main,at:controls,y:rect.midY,highlightFirst:expanded)
        guard expanded else { return }
        // Clip the middle as the edges move apart. Keycaps always keep their
        // natural size, including when a transition reverses mid-flight.
        let available = rect.width-compactWidth
        guard available > 24, let context = NSGraphicsContext.current?.cgContext else { return }
        let progress = min(1,available/(details.width+24))
        context.clip(to:CGRect(x:divider+2,y:rect.minY,width:available,height:rect.height))
        context.setAlpha(progress*progress)
        context.beginTransparencyLayer(auxiliaryInfo:nil)
        ink.withAlphaComponent(0.19).setFill()
        CGRect(x:controls-12,y:rect.midY-7,width:0.75,height:14).fill()
        draw(details,at:divider+12,y:rect.midY)
        context.endTransparencyLayer()
    }
}

final class ShortcutGuideView: NSView {
    private final class Content: NSView {
        override var isFlipped: Bool { true }
        var guide: ShortcutGuide? { didSet { needsDisplay = true } }
        var busy = false { didSet { needsDisplay = true } }
        override func draw(_ dirtyRect: NSRect) { guide?.draw(in:bounds,busy:busy) }
    }

    private let content = Content()
    private let spinner = NSProgressIndicator()
    private var delay: Task<Void,Never>?
    private var transition: Task<Void,Never>?
    private(set) var destination = CGRect.zero
    private(set) var onGlass = false

    override init(frame: NSRect) {
        super.init(frame:frame)
        wantsLayer = true
        if #available(macOS 26, *) {
            let glass = NSGlassEffectView(frame:bounds)
            glass.cornerRadius = 18
            glass.style = .clear
            glass.autoresizingMask = [.width,.height]
            addSubview(glass)
            onGlass = true
        }
        content.frame = bounds
        content.autoresizingMask = [.width,.height]
        addSubview(content)
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isIndeterminate = true
        spinner.isHidden = true
        spinner.frame = CGRect(x:14,y:10,width:16,height:16)
        addSubview(spinner)
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func setSearching(_ searching: Bool) {
        guard searching else {
            delay?.cancel()
            delay = nil
            if content.busy {
                spinner.stopAnimation(nil)
                spinner.isHidden = true
                content.busy = false
            }
            return
        }
        guard delay == nil else { return }
        delay = Task { @MainActor [weak self] in
            try? await Task.sleep(for:.milliseconds(350))
            guard !Task.isCancelled, let self else { return }
            content.busy = true
            spinner.isHidden = false
            spinner.startAnimation(nil)
        }
    }

    func reset() {
        transition?.cancel()
        transition = nil
        setSearching(false)
        isHidden = true
    }

    func show(_ guide: ShortcutGuide, at rect: CGRect, searching: Bool, animated: Bool) {
        setSearching(searching)
        if transition != nil && destination == rect && !animated {
            // Tab can change the pane counter without changing the target width.
            if guide.expanded { content.guide = guide }
            return
        }
        transition?.cancel()
        transition = nil
        let start = frame
        let previous = content.guide
        let canResize = animated && !isHidden && start.width != rect.width && start.minY == rect.minY &&
            !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        destination = rect
        isHidden = false
        guard canResize, let screen = window?.screen ?? NSScreen.main else {
            content.guide = guide
            frame = rect
            return
        }
        // On collapse keep drawing the shortcuts until their space closes.
        content.guide = guide.expanded ? guide : previous
        transition = Task { @MainActor [weak self] in
            guard !Task.isCancelled else { return }
            let frames = DisplayFrames(screen:screen)
            defer { frames.stop() }
            let began = CACurrentMediaTime()
            let duration = guide.expanded ? 0.22 : 0.17
            for await tick in frames.ticks {
                guard !Task.isCancelled, let self else { return }
                let t = min(1,max(0,(tick-began)/duration))
                let progress = 1-pow(1-t,3)
                frame = CGRect(x:start.minX+(rect.minX-start.minX)*progress,y:rect.minY,
                               width:start.width+(rect.width-start.width)*progress,height:rect.height)
                content.needsDisplay = true
                if t == 1 {
                    if !guide.expanded { content.guide = guide }
                    transition = nil
                    return
                }
            }
        }
    }
}
