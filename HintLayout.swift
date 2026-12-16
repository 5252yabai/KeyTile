import AppKit

struct HintLayout {
    let badges: [CGRect]
    let guide: CGRect

    init(_ hints: [Hint], bounds: CGRect, guideSize: CGSize, search: CGRect, twoKeys: Bool = false) {
        // Code order stays fixed when more controls arrive above the first batch.
        let order = hints.indices.sorted { hints[$0].frame.midY < hints[$1].frame.midY }
        let frames = order.map { hints[$0].frame }
        let safe = bounds.insetBy(dx:3,dy:3)
        let corners = [safe.minX+9,safe.maxX-guideSize.width-9,safe.midX-guideSize.width/2]
        let guides = corners.map { CGRect(x:$0,y:safe.maxY-guideSize.height-9,width:guideSize.width,height:guideSize.height) }
        func coverage(_ r: CGRect) -> Int { frames.filter { $0.intersects(r) }.count }
        let bar = guides.min { coverage($0) < coverage($1) }!
        guide = bar
        var taken = [bar,search]
        var boxes = Array(repeating:CGRect.zero,count:hints.count)
        let width: CGFloat = twoKeys || hints.count > Hint.alphabet.count ? 20 : 17
        func box(_ x: CGFloat, _ y: CGFloat) -> CGRect {
            CGRect(x:min(max(x-width/2,safe.minX),safe.maxX-width).rounded(),
                   y:min(max(y-8,safe.minY),safe.maxY-16).rounded(),width:width,height:16)
        }
        func free(_ rect: CGRect) -> Bool {
            let padded = rect.insetBy(dx:-2,dy:-2)
            return !taken.contains { $0.intersects(padded) }
        }
        var row = 0
        while row < hints.count {
            var end = row+1
            while end < hints.count && frames[end].midY-frames[row].midY <= 5 { end += 1 }
            let middle = (frames[row].midY+frames[end-1].midY)/2
            let lift = min(12,max(9,frames[row..<end].map(\.height).min()! * 0.45))
            let baseline = middle-lift
            for i in (row..<end).sorted(by:{ frames[$0].midX < frames[$1].midX }) {
                let f = frames[i]
                let x = hints[order[i]].isTab && f.width > 80 ? f.maxX-width/2-5 : f.midX
                // Keep the badge on the control. Only other badges and the HUD displace it.
                let options = [box(x,baseline),box(x+7,baseline),box(x-7,baseline),
                               box(x,baseline+19),box(x,baseline-19)]
                var chosen = options.first(where:free)
                if chosen == nil {
                    for n in 1...Int(bounds.height/19+1) {
                        let offset = CGFloat(n)*19
                        chosen = [box(x,middle-offset),box(x,middle+offset)].first(where:free)
                        if chosen != nil { break }
                    }
                }
                let rect = chosen ?? options[0]
                taken.append(rect)
                boxes[order[i]] = rect
            }
            row = end
        }
        badges = boxes
    }
}
