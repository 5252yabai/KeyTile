import AppKit

struct ShortcutGuide {
    private let items: [(key:NSAttributedString,action:NSAttributedString)]
    private let onGlass: Bool
    private static let glassInk = NSColor(name:nil) { appearance in
        appearance.bestMatch(from:[.aqua,.darkAqua]) == .darkAqua ? .white : .black
    }
    private let ink: NSColor
    let size: CGSize

    init(_ shortcuts: [(String,String)], onGlass: Bool = false) {
        self.onGlass = onGlass
        let ink: NSColor = onGlass ? Self.glassInk : .white
        self.ink = ink
        items = shortcuts.map { key,action in
            let cap = NSAttributedString(string:key,attributes:[
                .font:NSFont.systemFont(ofSize:key.count > 1 ? 10 : 12,weight:.semibold),
                .foregroundColor:ink])
            let text = NSAttributedString(string:action,attributes:[
                .font:NSFont.systemFont(ofSize:11,weight:.medium),
                .foregroundColor:onGlass ? ink : NSColor(white:1,alpha:0.94)])
            return (cap,text)
        }
        let total = items.reduce(CGFloat(0)) { width,item in
            width + Self.keyWidth(item.key) + ceil(item.action.size().width) + 14
        }
        size = CGSize(width:total+10,height:30)
    }

    private static func keyWidth(_ key: NSAttributedString) -> CGFloat {
        key.length == 0 ? 0 : max(18,ceil(key.size().width)+9)+5
    }

    func draw(in rect: CGRect) {
        let workspace = NSWorkspace.shared
        let solid = workspace.accessibilityDisplayShouldReduceTransparency || workspace.accessibilityDisplayShouldIncreaseContrast
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        if onGlass && !solid {
            let body = NSBezierPath(roundedRect:rect.insetBy(dx:1,dy:1),xRadius:14,yRadius:14)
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
            let radius: CGFloat = onGlass ? 15 : 11
            let body = NSBezierPath(roundedRect:rect,xRadius:radius,yRadius:radius)
            let background = onGlass ? NSColor.textBackgroundColor : NSColor(srgbRed:0.06,green:0.08,blue:0.14,alpha:solid ? 1 : 0.88)
            background.setFill()
            body.fill()
            ink.withAlphaComponent(0.32).setStroke()
            body.lineWidth = 0.75
            body.stroke()
        }
        var x = rect.minX + 12
        for (key,action) in items {
            if key.length > 0 {
                let width = Self.keyWidth(key)
                let cap = CGRect(x:x,y:rect.midY-9,width:width-5,height:18)
                let shape = NSBezierPath(roundedRect:cap,xRadius:4,yRadius:4)
                NSColor.white.withAlphaComponent(onGlass ? 0.15 : 0.13).setFill()
                shape.fill()
                ink.withAlphaComponent(onGlass ? 0.19 : 0.32).setStroke()
                shape.lineWidth = 0.5
                shape.stroke()
                key.draw(at:CGPoint(x:cap.midX-key.size().width/2,y:cap.midY-key.size().height/2))
                x += width
            }
            action.draw(at:CGPoint(x:x,y:rect.midY-action.size().height/2))
            x += ceil(action.size().width)+14
        }
    }
}

final class HintGuideView: NSView {
    override var isFlipped: Bool { true }
    var guide: ShortcutGuide? { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        guide?.draw(in:bounds)
    }
}
