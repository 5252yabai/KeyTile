import AppKit

// Some terminals expose the whole scrollback with no range geometry. Locate
// the repeated cells in "tt" and "//", then compare the repetition pattern
// of the entire AX address. Pixels never supply any part of the URL.
struct LinkPosition {
    private let width, height: Int
    private let gray: [UInt8]

    init?(_ image: CGImage) {
        let w = image.width, h = image.height
        guard w >= 100, h >= 24, w <= 16384, h <= 16384, w*h <= 32_000_000 else { return nil }
        var data = [UInt8](repeating:0,count:w*h)
        guard data.withUnsafeMutableBytes({ buffer -> Bool in
            guard let context = CGContext(data:buffer.baseAddress,width:w,height:h,bitsPerComponent:8,
                                          bytesPerRow:w,space:CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo:CGImageAlphaInfo.none.rawValue) else { return false }
            context.draw(image,in:CGRect(x:0,y:0,width:w,height:h))
            return true
        }) else { return nil }
        width = w
        height = h
        gray = data
    }

    // Trace a diagonal edge in both directions to find its midpoint.
    private func slash(_ x: Int, _ y: Int) -> (x:Int,y:Int,height:Int)? {
        let positive = gray[y*width+x] > gray[y*width+x-1]
        func edge(_ col: Int, _ row: Int) -> Bool {
            guard col > 0, col < width else { return false }
            let i = row*width+col
            let delta = Int(gray[i])-Int(gray[i-1])
            return positive ? delta > 28 : delta < -28
        }
        func follow(_ direction: Int) -> (Int,Int) {
            var col = x, row = y
            for _ in 0..<90 {
                let next = row+direction
                guard next >= 0, next < height else { break }
                if !edge(col,next) {
                    if edge(col-direction,next) { col -= direction }
                    else { break }
                }
                row = next
            }
            return (col,row)
        }
        let (right,top) = follow(-1)
        let (left,bottom) = follow(1)
        let h = bottom-top
        guard (11...90).contains(h), right-left >= h/4, right-left <= h*3/4 else { return nil }
        return ((left+right)/2,(top+bottom)/2,h)
    }

    private struct Candidate {
        let link: TextLink
        let bytes: [UInt8]
        let slash: Int

        init?(_ link: TextLink) {
            let address = link.url.absoluteString
            guard address.hasPrefix("https://") || address.hasPrefix("http://"),
                  address.utf8.count == link.range.length else { return nil }
            self.link = link
            bytes = Array(address.utf8)
            slash = address.hasPrefix("https://") ? 6 : 5
        }
    }

    // The same letter must have the same ink everywhere, and different
    // letters must differ. Exclude :// because it can be a single ligature.
    private func match(_ candidates: [Candidate], start: Int, step: Int, rows: ClosedRange<Int>) -> TextLink? {
        var cells = [Int:Int]()
        func glyph(_ col: Int) -> Int {
            if let cached = cells[col] { return cached }
            let left = start+col*step+step/6
            var hash = Hasher()
            for row in rows {
                let offset = row*width+left
                hash.combine(gray[offset..<(offset+step-step/3)])
            }
            let value = hash.finalize()
            cells[col] = value
            return value
        }
        func empty(_ left: Int) -> Bool {
            guard left+step <= width else { return true }
            for row in rows {
                let x = row*width+left+step/5
                for i in 1..<(step*3/5) where abs(Int(gray[x+i])-Int(gray[x])) > 28 { return false }
            }
            return true
        }
        var result: TextLink?
        for candidate in candidates {
            let leading = candidate.slash, bytes = candidate.bytes
            let origin = start-leading*step
            guard origin >= 0, origin+bytes.count*step <= width,
                  glyph(1-leading) == glyph(2-leading),
                  !candidate.link.followedBySpace || empty(origin+bytes.count*step) else { continue }
            var mapping = [UInt8:Int](), used = Set<Int>()
            guard bytes.indices.allSatisfy({ index in
                if (leading-1...leading+1).contains(index) { return true }
                if (bytes[index] >= 65 || (48...57).contains(bytes[index])), empty(origin+index*step) { return false }
                let shape = glyph(index-leading), byte = bytes[index]
                if let expected = mapping[byte] { return expected == shape }
                mapping[byte] = shape
                return used.insert(shape).inserted
            }), bytes.count-3-mapping.count >= 3 else { continue }
            guard result == nil else { return nil }
            result = candidate.link
            result?.frame = CGRect(x:origin,y:rows.lowerBound,width:bytes.count*step,height:rows.count)
        }
        return result
    }

    // Ghostty draws a solid underline across cells. Only propose runs with ink above them.
    func underlines(in clip: CGRect) -> [CGRect] {
        var found = [CGRect]()
        let scale = CGAffineTransform(scaleX:clip.width/CGFloat(width),y:clip.height/CGFloat(height))
        for y in 20..<(height-3) {
            if Task.isCancelled { return [] }
            let row = y*width
            var x = 0
            while x < width {
                let start = x, ink = gray[row+x]
                repeat { x += 1 } while x < width && gray[row+x] == ink
                guard x-start >= 40 else { continue }
                var edges = 0, strokes = 0
                for column in stride(from:start,to:x,by:4) {
                    let i = row+column
                    guard abs(Int(gray[i-width])-Int(ink)) > 32,
                          abs(Int(gray[i+3*width])-Int(ink)) > 32 else { continue }
                    edges += 1
                    if (4...20).contains(where:{ abs(Int(gray[i-width*$0])-Int(ink)) < 20 }) {
                        strokes += 1
                    }
                }
                guard edges*5 >= x-start, strokes*20 >= x-start else { continue }
                let box = CGRect(x:start,y:y-20,width:x-start,height:22)
                found.append(box.applying(scale).offsetBy(dx:clip.minX,dy:clip.minY))
                if found.count == 24 { return found }
            }
        }
        return found
    }

    func locate(_ links: [TextLink], in clip: CGRect) -> [TextLink] {
        let candidates = links.compactMap(Candidate.init)
        guard !candidates.isEmpty else { return [] }
        var found = [TextLink]()
        for y in stride(from:4,to:height-4,by:7) {
            if Task.isCancelled { return [] }
            var previous = [0,0]
            for x in 1..<width {
                let i = y*width+x
                guard abs(Int(gray[i])-Int(gray[i-1])) > 28 else { continue }
                let sign = gray[i] > gray[i-1] ? 0 : 1
                let last = previous[sign]
                let step = x-last
                previous[sign] = x
                guard (9...48).contains(step), last >= step*5, x+step*2 < width,
                      let edge = slash(last,y), let other = slash(x,y),
                      abs(other.y-edge.y) <= 2, abs(other.height-edge.height) <= 3 else { continue }
                let rows = (edge.y-edge.height/2)...(edge.y+edge.height/2)
                let pitch = other.x-edge.x
                // Some fonts tighten the slashes in the :// ligature.
                for cell in [pitch, pitch*4/3, (pitch*4+2)/3] {
                    guard (10...48).contains(cell), (cell...2*cell).contains(edge.height),
                          var link = match(candidates,start:edge.x-cell/2+cell/12,step:cell,rows:rows),
                          let box = link.frame else { continue }
                    let frame = box.applying(CGAffineTransform(scaleX:clip.width/CGFloat(width),y:clip.height/CGFloat(height)))
                        .offsetBy(dx:clip.minX,dy:clip.minY)
                    guard !found.contains(where:{ $0.frame?.intersects(frame) == true }) else { continue }
                    link.frame = frame
                    found.append(link)
                    if found.count >= 100 { return found }
                }
            }
        }
        return found
    }
}
