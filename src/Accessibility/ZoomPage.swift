import AppKit
import ScreenCaptureKit
import Vision

// All geometry here is in global Quartz points until the final Hint is built.
struct ZoomPage {
    let content: CGRect
    let viewport: CGRect
    var controls = [Hint]()
    private var labels = [Text]()

    var needsScale: Bool { content == viewport }

    init?(content: CGRect, viewport: CGRect, pinched: Bool = false) {
        guard viewport.width > 0, viewport.height > 0,
              abs(content.minX-viewport.minX) <= 1, abs(content.minY-viewport.minY) <= 1 else { return nil }
        let sameSize = abs(content.width-viewport.width) <= 1 && abs(content.height-viewport.height) <= 1
        let scaled = content.width > viewport.width+1 && content.height > viewport.height+1 &&
            abs(content.width/viewport.width-content.height/viewport.height) < 0.02
        guard scaled || (pinched && sameSize) else { return nil }
        self.content = sameSize ? viewport : content
        self.viewport = viewport
    }

    struct Text {
        let key: String
        let rect: CGRect
        let source: String
        let element: AXUIElement?

        init(_ text: String, _ rect: CGRect, element: AXUIElement? = nil) {
            source = String(text.prefix(512))
            key = source.lowercased().filter { $0.isLetter || $0.isNumber }
            self.rect = rect
            self.element = element
        }

        // AX ranges count UTF-16 units in the original text, including spaces and punctuation.
        func uniqueRange(of fragment: String) -> CFRange? {
            guard let match = key.range(of:fragment),
                  key.range(of:fragment,options:.backwards) == match else { return nil }
            let from = key.distance(from:key.startIndex,to:match.lowerBound)
            let to = from+fragment.count
            var index = 0, units = 0, start = 0
            for character in source {
                let length = character.utf16.count
                if character.isLetter || character.isNumber {
                    if index == from { start = units }
                    index += 1
                    if index == to { return CFRange(location:start,length:units+length-start) }
                }
                units += length
            }
            return nil
        }
    }

    mutating func addText(_ name: String, _ frame: CGRect, element: AXUIElement? = nil) {
        let label = Text(name,frame,element:element)
        if label.key.count >= 2 && content.intersects(frame) { labels.append(label) }
    }

    // A cropped final glyph is often misread. Use the opposite, intact edge as the anchor.
    private func clippedKey(_ line: Text) -> (key: String, right: Bool)? {
        guard line.key.count >= 8 else { return nil }
        let margin = max(10,line.rect.height)
        let right = line.rect.maxX >= viewport.maxX-margin
        let left = line.rect.minX <= viewport.minX+margin
        guard left != right else { return nil }
        return (right ? String(line.key.dropLast()) : String(line.key.dropFirst()),right)
    }

    private static func rangeBounds(_ element: AXUIElement, _ range: CFRange) -> CGRect? {
        var range = range, value: CFTypeRef?, rect = CGRect.zero
        guard let param = AXValueCreate(.cfRange,&range),
              AXUIElementCopyParameterizedAttributeValue(element,kAXBoundsForRangeParameterizedAttribute as CFString,
                                                          param,&value) == .success,
              let value, CFGetTypeID(value) == AXValueGetTypeID(),
              AXValueGetValue(value as! AXValue,.cgRect,&rect), !rect.isEmpty else { return nil }
        return rect
    }

    // Vision reads lines. Chromium may expose one AXStaticText for an entire paragraph.
    private func lineBounds(_ line: Text, lookup: (AXUIElement,CFRange) -> CGRect?) -> CGRect? {
        guard line.key.count >= 8 else { return nil }
        let matches = labels.filter { $0.element != nil && $0.key.contains(line.key) }
        guard matches.count == 1, let label = matches.first, let element = label.element,
              let range = label.uniqueRange(of:line.key), let raw = lookup(element,range) else { return nil }
        // Chromium reports range bounds before pinch scaling, unlike AXPosition and AXSize.
        let scale = content.width/viewport.width
        let scaled = CGRect(x:viewport.minX+(raw.minX-viewport.minX)*scale,
                            y:viewport.minY+(raw.minY-viewport.minY)*scale,
                            width:raw.width*scale,height:raw.height*scale)
        return [scaled,raw].first {
            label.rect.insetBy(dx:-5,dy:-5).contains($0) &&
                (needsScale || abs($0.width-line.rect.width) < max(12,line.rect.width*0.08)) &&
                $0.height < line.rect.height*1.7
        }
    }

    struct Alignment {
        let offset: CGPoint
        let anchors: [CGRect]
        var scale: CGFloat = 1

        func project(_ rect: CGRect, in viewport: CGRect) -> CGRect {
            CGRect(x:viewport.minX+(rect.minX-viewport.minX)*scale-offset.x,
                   y:viewport.minY+(rect.minY-viewport.minY)*scale-offset.y,
                   width:rect.width*scale,height:rect.height*scale)
        }
    }

    // After a pinch Chromium can leave the whole AX tree at 1x, including the web area.
    // Fit scale and pan together using distinct text runs with consistent sizes and positions.
    private func measuredAlignment(_ pairs: [(source: CGRect, line: CGRect)]) -> Alignment? {
        guard pairs.count >= 2 else { return nil }
        // Vision may include an adjacent checkbox in a line. The opposite edge and
        // baseline still line up when the gesture has returned to the default scale.
        let normal = pairs.filter { a,b in
            abs(a.midY-b.midY) <= 5 && abs(a.width-b.width) <= max(12,a.width*0.35) &&
                min(abs(a.minX-b.minX),abs(a.maxX-b.maxX),abs(a.midX-b.midX)) <= 5
        }
        if normal.count >= 2, normal.count*2 > pairs.count {
            return Alignment(offset:.zero,anchors:normal.prefix(2).map { $0.line })
        }
        var bestCount = 0
        var spread: CGFloat = 0
        var result: Alignment?
        for i in pairs.indices {
            for j in pairs.indices where j > i {
                let a = pairs[i], b = pairs[j]
                let dx = a.source.midX-b.source.midX, dy = a.source.midY-b.source.midY
                let distance = dx*dx+dy*dy
                guard distance >= 30*30 else { continue }
                let scale = (dx*(a.line.midX-b.line.midX)+dy*(a.line.midY-b.line.midY))/distance
                guard scale > 1.025 && scale <= 8 else { continue }
                let x = (a.source.midX-viewport.minX)*scale-(a.line.midX-viewport.minX)
                let y = (a.source.midY-viewport.minY)*scale-(a.line.midY-viewport.minY)
                guard x >= -10, y >= -10, x <= viewport.width*(scale-1)+10,
                      y <= viewport.height*(scale-1)+10 else { continue }
                let fit = Alignment(offset:CGPoint(x:x,y:y),anchors:[a.line,b.line],scale:scale)
                let agreeing = pairs.indices.filter { k in
                    let projected = fit.project(pairs[k].source,in:viewport), line = pairs[k].line
                    return abs(projected.midX-line.midX) <= 7 && abs(projected.midY-line.midY) <= 7 &&
                        abs(projected.width-line.width) <= max(10,line.width*0.09)
                }
                guard agreeing.count >= 2, agreeing.contains(i), agreeing.contains(j),
                      agreeing.count > bestCount || (agreeing.count == bestCount && distance > spread) else { continue }
                result = fit
                bestCount = agreeing.count
                spread = distance
            }
        }
        return bestCount*2 > pairs.count ? result : nil
    }

    // Require multiple independent labels to agree. Duplicated names cannot anchor a pan.
    func alignment(_ visible: [Text], lookup: (AXUIElement,CFRange) -> CGRect? = ZoomPage.rangeBounds) -> Alignment? {
        let byName = Dictionary(grouping:labels,by:\.key)
        let observations = Dictionary(grouping:visible,by:\.key)
        if needsScale {
            var pairs = [(source: CGRect, line: CGRect)]()
            for line in visible.sorted(by:{ $0.rect.width > $1.rect.width }) {
                guard line.key.count >= 4, observations[line.key]?.count == 1 else { continue }
                if let matches = byName[line.key] {
                    if matches.count == 1 { pairs.append((matches[0].rect,line.rect)) }
                } else if let source = lineBounds(line,lookup:lookup) {
                    pairs.append((source,line.rect))
                }
                if pairs.count == 24 { break }
            }
            return measuredAlignment(pairs)
        }
        var offsets = [(point: CGPoint, line: CGRect)]()
        for (key,items) in observations where items.count == 1 {
            let line = items[0], b = line.rect
            let dx, dy: CGFloat
            if let sources = byName[key] {
                guard sources.count == 1 else { continue }
                dx = sources[0].rect.midX-b.midX
                dy = sources[0].rect.midY-b.midY
            } else if let a = lineBounds(line,lookup:lookup) {
                dx = a.midX-b.midX
                dy = a.midY-b.midY
            } else if let part = clippedKey(line) {
                let matches = labels.filter { part.right ? $0.key.hasPrefix(part.key) : $0.key.hasSuffix(part.key) }
                guard matches.count == 1 else { continue }
                let a = matches[0].rect
                dx = part.right ? a.minX-b.minX : a.maxX-b.maxX
                dy = a.midY-b.midY
            } else { continue }
            guard dx >= -6, dy >= -6, dx <= content.width-viewport.width+6,
                  dy <= content.height-viewport.height+6 else { continue }
            offsets.append((CGPoint(x:dx,y:dy),b))
        }
        func close(_ a: CGPoint, _ b: CGPoint) -> Bool {
            abs(a.x-b.x) <= 7 && abs(a.y-b.y) <= 7
        }
        guard offsets.count >= 2 else { return nil }
        var best = [(point: CGPoint, line: CGRect)]()
        for p in offsets {
            let cluster = offsets.filter { close(p.point,$0.point) }
            if cluster.count > best.count { best = cluster }
        }
        guard best.count * 2 > offsets.count else { return nil }
        func median(_ values: [CGFloat], _ limit: CGFloat) -> CGFloat {
            let sorted = values.sorted(), n = sorted.count
            return min(limit,max(0,(sorted[(n-1)/2]+sorted[n/2])/2))
        }
        let offset = CGPoint(x:median(best.map { $0.point.x },content.width-viewport.width),
                             y:median(best.map { $0.point.y },content.height-viewport.height))
        let anchors = best.map { $0.line }.sorted { $0.width > $1.width }.prefix(2)
        return Alignment(offset:offset,anchors:Array(anchors))
    }

    enum Resolution {
        case normal
        case verified([Hint])
        case unknown
    }

    func resolve(_ scope: HintScope) async -> Resolution {
        let clip = viewport.intersection(scope.screen)
        guard !clip.isEmpty, !Task.isCancelled,
              let image = await ZoomImage.capture(clip,in:scope) else { return .unknown }
        let visible = image.recognize()
        guard !Task.isCancelled, let match = alignment(visible) else { return .unknown }
        if needsScale && match.scale == 1 {
            return .normal
        }
        return .verified(corrected(scope.screen,image:image,visible:visible,match:match))
    }

    func corrected(_ screen: CGRect, image: ZoomImage, visible: [Text], match: Alignment) -> [Hint] {
        // OCR can split a link at punctuation or at the edge of the viewport.
        let textControls = controls.filter { $0.webRole != kAXCheckBoxRole }.compactMap { hint -> (Hint,CGRect)? in
            let projected = match.project(hint.frame,in:viewport).intersection(image.clip)
            guard projected.width >= 8, projected.height >= 8 else { return nil }
            let key = Text(hint.title,projected).key
            let lines = visible.filter { line in
                let part = line.rect.intersection(projected)
                return !line.key.isEmpty && part.width >= line.rect.width * 0.75 && part.height >= line.rect.height * 0.75
            }
            let direct = lines.first { line in
                if key == line.key || (line.key.count >= 5 && key.contains(line.key)) { return true }
                guard let cropped = clippedKey(line) else { return false }
                return cropped.right ? key.hasPrefix(cropped.key) : key.hasSuffix(cropped.key)
            }
            // A card may expose an accessible name that differs from its visible headline.
            let text = direct ?? lines.first { line in
                guard hint.webRole == "AXLink" || hint.isPressGroup, line.key.count >= 5 else { return false }
                let center = CGPoint(x:line.rect.midX,y:line.rect.midY)
                return labels.contains { label in
                    guard match.project(label.rect,in:viewport).contains(center), label.key.contains(line.key), let node = label.element else { return false }
                    return hint.ownsText(node)
                }
            }
            guard let text else { return nil }
            return (hint,projected.intersection(text.rect))
        }
        var verified = textControls
        // Navigation icons are often links. Menu triggers can also be popup buttons.
        // Only activate a verified icon through its own accessibility action.
        let zoom = needsScale ? match.scale : content.width/viewport.width
        let rows = textControls.compactMap { hint, _ in
            hint.isIconCandidate ? match.project(hint.frame,in:viewport) : nil
        }
        var icons = Set<AXUIElement>()
        for control in controls where control.isIconCandidate {
            let rect = match.project(control.frame,in:viewport)
            guard rect.intersects(image.clip),
                  !textControls.contains(where:{ CFEqual($0.0.element,control.element) }) else { continue }
            let target: CGRect?
            if rect.width > rect.height*2 {
                // A menu's accessible name can include more than its visible caption.
                let name = Text(control.title,rect).key
                guard !visible.contains(where:{ $0.key.count >= 2 && rect.contains($0.rect) && !name.contains($0.key) }) else { continue }
                target = image.rowIconTarget(rect,zoom:zoom,verifiedRows:rows)
            } else {
                guard !visible.contains(where:{ $0.key.count >= 2 && $0.rect.intersects(rect) }) else { continue }
                target = image.iconTarget(rect,zoom:zoom)
            }
            guard let target, Hint.supportsPress(control.element) else { continue }
            verified.append((control,target))
            icons.insert(control.element)
        }
        for box in controls where box.webRole == kAXCheckBoxRole {
            let rect = match.project(box.frame,in:viewport)
            guard image.clip.contains(rect), image.hasBox(rect),
                  textControls.contains(where:{ abs($0.1.midY-rect.midY) <= rect.height/2 }) else { continue }
            verified.append((box,rect))
        }
        guard !verified.isEmpty else { return [] }
        let fullSignature = image.signature
        return verified.compactMap { hint, target in
            let point = CGPoint(x:target.midX,y:target.midY)
            guard !verified.contains(where:{ !CFEqual(hint.element,$0.0.element) && $0.1.contains(point) }) else { return nil }
            // A playing video elsewhere in the viewport must not disable a named AXPress.
            // Check the icon, its immediate surroundings and the two lines that established the pan.
            let icon = icons.contains(hint.element)
            let regions = icon ? match.anchors + [target.insetBy(dx:-6,dy:-6).intersection(image.clip)] : []
            guard let signature = icon ? image.signature(in:regions) : fullSignature else { return nil }
            var result = hint
            result.frame = target.offsetBy(dx:-screen.minX,dy:-screen.minY)
            result.proof = ZoomProof(content:content,viewport:viewport,original:hint.frame,
                                     target:target,clip:image.clip,signature:signature,regions:regions)
            return result
        }
    }
}

struct ZoomProof {
    let content, viewport, original, target, clip: CGRect
    let signature: Int
    let regions: [CGRect]
    var icon: Bool { !regions.isEmpty }

    func unchanged(_ scope: HintScope) async -> Bool {
        guard let image = await ZoomImage.capture(clip,in:scope) else { return false }
        return image.signature(in:regions) == signature
    }
}

struct ZoomImage {
    let clip: CGRect
    let image: CGImage
    private let pixels: CFData?

    init(clip: CGRect, image: CGImage) {
        self.clip = clip
        self.image = image
        pixels = image.dataProvider?.data
    }

    static func capture(_ clip: CGRect, in scope: HintScope) async -> Self? {
        guard #available(macOS 14, *), CGPreflightScreenCaptureAccess(),
              NSWorkspace.shared.frontmostApplication?.processIdentifier == scope.pid,
              let window = Hint.focusedWindow(scope.pid), CFEqual(window,scope.window),
              Hint.document(window) == scope.document,
              let content = try? await SCShareableContent.excludingDesktopWindows(true,onScreenWindowsOnly:true),
              let display = content.displays.first(where:{ $0.frame == scope.screen }),
              !Task.isCancelled else { return nil }
        let own = content.applications.filter { $0.processID == getpid() }
        let filter = SCContentFilter(display:display,excludingApplications:own,exceptingWindows:[])
        let config = SCStreamConfiguration()
        config.showsCursor = false
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.sourceRect = clip.offsetBy(dx:-scope.screen.minX,dy:-scope.screen.minY)
        config.width = Int((clip.width*2).rounded())
        config.height = Int((clip.height*2).rounded())
        guard let image = try? await SCScreenshotManager.captureImage(contentFilter:filter,configuration:config),
              !Task.isCancelled, NSWorkspace.shared.frontmostApplication?.processIdentifier == scope.pid else { return nil }
        return ZoomImage(clip:clip,image:image)
    }

    func recognize() -> [ZoomPage.Text] {
        let request = VNRecognizeTextRequest()
        request.recognitionLanguages = ["ko-KR","en-US"]
        request.usesLanguageCorrection = false
        do { try VNImageRequestHandler(cgImage:image).perform([request]) } catch { return [] }
        return (request.results ?? []).compactMap { observation in
            guard let best = observation.topCandidates(1).first, best.confidence >= 0.5 else { return nil }
            let b = observation.boundingBox
            return ZoomPage.Text(best.string,CGRect(x:clip.minX+b.minX*clip.width,y:clip.minY+(1-b.maxY)*clip.height,
                                                   width:b.width*clip.width,height:b.height*clip.height))
        }
    }

    // Keep only a process-local digest between display and selection.
    var signature: Int? { signature(in:[]) }

    func signature(in regions: [CGRect]) -> Int? {
        var hash = Hasher()
        guard let data = pixels, let start = CFDataGetBytePtr(data),
              image.bitsPerPixel == 32, image.width > 0, image.height > 0,
              CFDataGetLength(data) >= image.bytesPerRow*image.height else { return nil }
        let scale = CGAffineTransform(scaleX:CGFloat(image.width)/clip.width,y:CGFloat(image.height)/clip.height)
        for region in regions.isEmpty ? [clip] : regions {
            let box = region.offsetBy(dx:-clip.minX,dy:-clip.minY).applying(scale).integral
                .intersection(CGRect(x:0,y:0,width:image.width,height:image.height))
            guard !box.isEmpty else { return nil }
            for y in Int(box.minY)..<Int(box.maxY) {
                let row = start+y*image.bytesPerRow+Int(box.minX)*4
                hash.combine(bytes:UnsafeRawBufferPointer(start:row,count:Int(box.width)*4))
            }
        }
        return hash.finalize()
    }

    private func grayscale(_ region: CGRect) -> [UInt8]? {
        let crop = region.offsetBy(dx:-clip.minX,dy:-clip.minY)
            .applying(CGAffineTransform(scaleX:CGFloat(image.width)/clip.width,y:CGFloat(image.height)/clip.height))
        guard let box = image.cropping(to:crop) else { return nil }
        var pixels = [UInt8](repeating:0,count:32*32)
        pixels.withUnsafeMutableBytes { buffer in
            let context = CGContext(data:buffer.baseAddress,width:32,height:32,bitsPerComponent:8,bytesPerRow:32,
                                   space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGImageAlphaInfo.none.rawValue)
            context?.draw(box,in:CGRect(x:0,y:0,width:32,height:32))
        }
        return pixels
    }

    // Some navigation links span the whole column. Only sample a leading icon when
    // two nearby, independently read captions establish the same column and row size.
    func rowIconTarget(_ rect: CGRect, zoom: CGFloat, verifiedRows: [CGRect]) -> CGRect? {
        let h = rect.height
        guard h >= 16, rect.width > 2*h, rect.width <= 8*h else { return nil }
        let peers = verifiedRows.filter {
            abs($0.minX-rect.minX) <= 3 && abs($0.width-rect.width) <= 3 &&
            abs($0.height-h) <= max(3,h*0.06) && abs($0.midY-rect.midY) <= 3.2*h &&
            abs($0.midY-rect.midY) >= 0.9*h
        }
        guard let first = peers.first, peers.contains(where:{ abs($0.midY-first.midY) >= 0.9*h }) else { return nil }
        return iconTarget(CGRect(x:rect.minX,y:rect.minY,width:h,height:h),zoom:zoom)
    }

    func iconTarget(_ rect: CGRect, zoom: CGFloat = 1) -> CGRect? {
        let size = min(rect.width,rect.height)
        let target = rect.intersection(clip)
        // Bound the control in layout points. Its visible size grows with the page.
        guard size >= 16, max(rect.width,rect.height) <= min(140*zoom,size*2),
              target.width >= max(10,rect.width*0.4), target.height >= max(10,rect.height*0.4) else { return nil }
        // Leave room for small errors in the measured pan. At a viewport edge, sample
        // only visible pixels and keep the label and pointer inside the visible hit box.
        let margin = min(12,max(8,size*0.25))
        let region = rect.insetBy(dx:-margin,dy:-margin).intersection(clip)
        if centeredGlyph(region,expected:rect) ||
            centeredGlyph(rect.insetBy(dx:4,dy:4).intersection(clip),expected:rect) {
            return target
        }
        // A clipped round button can fill most of the sample. Verify its inner symbol
        // only if the control's center is still on screen.
        if !clip.contains(rect), abs(rect.width-rect.height) <= size*0.1,
           clip.contains(CGPoint(x:rect.midX,y:rect.midY)),
           centeredGlyph(rect.insetBy(dx:size*0.2,dy:size*0.2).intersection(clip),expected:rect) {
            return target
        }
        return nil
    }

    private func centeredGlyph(_ rect: CGRect, expected: CGRect) -> Bool {
        guard let pixels = grayscale(rect) else { return false }
        let corners = [0,31,992,1023].map { Int(pixels[$0]) }
        let background = corners.reduce(0,+)/4
        guard corners.allSatisfy({ abs($0-background) < 16 }) else { return false }
        var ink = CGRect.null, count = 0
        for i in pixels.indices where abs(Int(pixels[i])-background) >= 32 {
            ink = ink.union(CGRect(x:i%32,y:i/32,width:1,height:1))
            count += 1
        }
        guard (16...480).contains(count), ink.width >= 5, ink.height >= 5 else { return false }
        func aligned(_ lower: CGFloat, _ upper: CGFloat, _ start: CGFloat, _ length: CGFloat,
                     _ center: CGFloat, _ clipStart: CGFloat, _ clipEnd: CGFloat) -> Bool {
            let cutStart = start <= clipStart && lower == 0
            let cutEnd = start+length >= clipEnd && upper == 32
            if cutStart || cutEnd {
                guard cutStart != cutEnd else { return false }
                let edge = cutStart ? start : start+length
                return abs(edge-center) <= length*0.45
            }
            let midpoint = start+(lower+upper)*length/64
            return lower >= 1 && upper <= 31 && abs(midpoint-center) <= max(5,length*0.13)
        }
        return aligned(ink.minX,ink.maxX,rect.minX,rect.width,expected.midX,clip.minX,clip.maxX) &&
               aligned(ink.minY,ink.maxY,rect.minY,rect.height,expected.midY,clip.minY,clip.maxY)
    }

    func hasBox(_ rect: CGRect) -> Bool {
        // Look for all four edges of a square around the predicted checkbox center.
        let size = min(rect.width,rect.height)
        guard size >= 10, size <= 128 else { return false }
        let region = CGRect(x:rect.midX-size/2,y:rect.midY-size/2,width:size,height:size)
            .insetBy(dx:-size*0.22,dy:-size*0.22)
        guard let pixels = grayscale(region) else { return false }
        func edge(_ index: (Int,Int) -> Int) -> Bool {
            (0..<12).contains { i in
                (10..<22).filter { j in abs(Int(pixels[index(i,j)])-Int(pixels[index(i+2,j)])) > 22 }.count >= 8
            }
        }
        return edge { $1*32+$0 } && edge { $1*32+31-$0 } && edge { $0*32+$1 } && edge { (31-$0)*32+$1 }
    }
}
