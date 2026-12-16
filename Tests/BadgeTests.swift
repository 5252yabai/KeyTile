import AppKit

@MainActor
func checkBadges() {
    let cache = BadgeCache()
    for scale in [2,1,2] {
        func pixels(_ draw: () -> Void) -> Data {
            let w = 30 * scale, h = 24 * scale
            let context = CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,
                                    space:CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.translateBy(x:0,y:CGFloat(h))
            context.scaleBy(x:CGFloat(scale),y:-CGFloat(scale))
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            NSGraphicsContext.current = NSGraphicsContext(cgContext:context,flipped:true)
            draw()
            return Data(bytes:context.data!,count:w*h*4)
        }
        for code in ["A","J;"] {
            let rect = CGRect(x:3,y:4,width:code.count == 1 ? 19 : 22,height:18)
            for typed in 0..<code.count {
                for hover in [false,true] {
                    let badge = Badge(code:code,typed:typed,hover:hover)
                    let reference = pixels {
                        badge.image(size:rect.size).draw(in:rect,from:.zero,operation:.sourceOver,
                                                        fraction:1,respectFlipped:true,hints:nil)
                    }
                    for _ in 0..<2 {
                        let actual = pixels { cache.draw(badge,in:rect) }
                        precondition(reference == actual, "Label changed at \(scale)x, \(badge)")
                    }
                }
            }
        }
    }
    print("Click, move and prefix artwork identical at 1x and 2x OK")
}
