import AppKit

struct HintLayout {
    let badges: [CGRect]
    let guide: CGRect

    init(_ hints: [Hint], bounds: CGRect, guideSize: CGSize, search: CGRect, twoKeys: Bool = false) {
        // Code order stays fixed when more controls arrive above the first batch.
        let order = hints.indices.sorted { hints[$0].frame.minY < hints[$1].frame.minY }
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
            CGRect(x:min(max(x,safe.minX),safe.maxX-width).rounded(),
                   y:min(max(y,safe.minY),safe.maxY-16).rounded(),width:width,height:16)
        }
        func free(_ rect: CGRect) -> Bool {
            let padded = rect.insetBy(dx:-2,dy:-2)
            return !taken.contains { $0.intersects(padded) }
        }
        var row = 0
        while row < hints.count {
            var end = row+1
            let top = frames[row].minY
            while end < hints.count && frames[end].minY-top <= 2 { end += 1 }
            // Place small controls (e.g. disclosure arrows) before the rows containing them.
            let indices = (row..<end).sorted {
                (frames[$0].width,frames[$0].minX) < (frames[$1].width,frames[$1].minX)
            }
            for i in indices {
                let x = frames[i].minX
                let options = [box(x,top),box(x+7,top),box(x-7,top)]
                var chosen = options.first(where:free)
                if chosen == nil, frames[i].width >= width * 2 + 2 {
                    for offset in stride(from:width+2,through:frames[i].width-width,by:width+2) {
                        let candidate = box(x+offset,top)
                        if free(candidate) { chosen = candidate; break }
                    }
                }
                if chosen == nil {
                    for n in 1...Int(bounds.height/19+1) {
                        let offset = CGFloat(n)*19
                        chosen = [box(x,top+offset),box(x,top-offset)].first(where:free)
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
