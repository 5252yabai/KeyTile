import AppKit

func checkZoomPage() {
    let screen = CGRect(x:-1200,y:160,width:1200,height:900)
    let viewport = CGRect(x:-1080,y:260,width:800,height:600)
    precondition(ZoomPage(content:viewport,viewport:viewport) == nil)
    func sample(_ shade: CGFloat, icon: Bool = false, motion: Bool = false) -> ZoomImage {
        let context = CGContext(data:nil,width:800,height:600,bitsPerComponent:8,bytesPerRow:0,
                                space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(gray:shade,alpha:1)
        context.fill(CGRect(origin:.zero,size:viewport.size))
        if icon {
            context.setStrokeColor(gray:0,alpha:1)
            context.setLineWidth(3)
            context.strokeEllipse(in:CGRect(x:782,y:286,width:28,height:28))
        }
        if motion {
            context.setFillColor(gray:0,alpha:1)
            context.fill(CGRect(x:30,y:100,width:120,height:60))
        }
        return ZoomImage(clip:viewport,image:context.makeImage()!)
    }
    let image = sample(1)
    precondition(image.signature != nil && image.signature == sample(1).signature && image.signature != sample(0).signature)
    let window = AXUIElementCreateApplication(getpid())
    for scale: CGFloat in [1.5,2.75] {
        let content = CGRect(origin:viewport.origin,size:CGSize(width:800*scale,height:600*scale))
        var page = ZoomPage(content:content,viewport:viewport)!
        let pan = CGPoint(x:200*(scale-1),y:240*(scale-1))
        let first = CGRect(x:viewport.minX+320,y:viewport.minY+60,width:620,height:40)
        let second = CGRect(x:viewport.minX+20,y:viewport.minY+230,width:260,height:40)
        let name = "화면 오른쪽에서 잘리는 긴 제목"
        for (title,rect) in [(name,first),("다른 항목",second),("가려진 대상",second.offsetBy(dx:0,dy:90)),
                            ("화면 밖",second.offsetBy(dx:0,dy:480))] {
            let ax = rect.offsetBy(dx:pan.x,dy:pan.y)
            page.addText(title,ax)
            page.controls.append(Hint(element:window,frame:ax,title:title,webRole:"AXLink"))
        }
        let lines = [ZoomPage.Text("화면 오른쪽에서 잘리는",first.intersection(viewport)),ZoomPage.Text("다른 항목",second)]
        let match = page.alignment(lines)!
        precondition(match.offset == pan)
        precondition(page.alignment([lines[1]]) == nil)
        precondition(page.alignment(lines+[lines[1]]) == nil)
        let hints = page.corrected(screen,image:image,visible:lines,match:match)
        precondition(hints.count == 2 && hints[0].proof?.target == first.intersection(viewport))
        precondition(hints[1].center == CGPoint(x:270,y:350))
        precondition(!image.hasBox(CGRect(x:-1030,y:300,width:30,height:30)))
    }
    // A headline and one paragraph: Vision sees separate lines, AX provides unscaled range bounds.
    var card = ZoomPage(content:CGRect(x:100,y:50,width:1600,height:1200),
                        viewport:CGRect(x:100,y:50,width:800,height:600))!
    let heading = CGRect(x:420,y:330,width:220,height:40)
    let body = CGRect(x:420,y:390,width:480,height:90)
    let prefix = "첫 번째 줄입니다. 🌊 "
    let suffix = "두 번째 줄을 대조합니다"
    card.addText("기사 제목",heading)
    card.addText(prefix+suffix,body,element:window)
    card.controls = [Hint(element:window,frame:heading.union(body),title:"기사를 읽기 · 기사 제목",webRole:"AXLink")]
    let lines = [ZoomPage.Text("기사 제목",heading.offsetBy(dx:-180,dy:-120)),
                 ZoomPage.Text(suffix,CGRect(x:240,y:320,width:320,height:40))]
    precondition(card.alignment(lines,lookup:{ _,_ in nil }) == nil)
    let shift = card.alignment(lines) { _, range in
        precondition(range.location == prefix.utf16.count && range.length == suffix.utf16.count)
        return CGRect(x:260,y:245,width:160,height:20)
    }
    precondition(shift?.offset == CGPoint(x:180,y:120))
    precondition(ZoomPage.Text(suffix+suffix,body).uniqueRange(of:"두번째줄을대조합니다") == nil)
    precondition(image.iconTarget(CGRect(x:-1030,y:300,width:40,height:40)) == nil)
    let clipped = CGRect(x:viewport.maxX-24,y:viewport.midY-20,width:40,height:40)
    for role in ["AXLink","AXButton","AXPopUpButton","AXMenuButton"] {
        precondition(Hint(element:window,frame:clipped,title:"Action",webRole:role).isIconCandidate)
    }
    precondition(!Hint(element:window,frame:clipped,title:"",webRole:"AXButton").isIconCandidate)
    let glyph = sample(1,icon:true)
    let partial = clipped.intersection(viewport)
    precondition(glyph.iconTarget(clipped) == partial)
    precondition(glyph.iconTarget(clipped.offsetBy(dx:20,dy:0)) == nil)
    // A wide, named navigation link can grow past 140pt after a pinch.
    let rail = CGRect(x:viewport.minX+32,y:viewport.minY+100,width:180,height:138)
    let context = CGContext(data:nil,width:800,height:600,bitsPerComponent:8,bytesPerRow:0,
                            space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(gray:0,alpha:1)
    context.fill(CGRect(origin:.zero,size:viewport.size))
    context.setStrokeColor(gray:1,alpha:1)
    context.setLineWidth(5)
    for i in 0..<3 {
        context.strokeEllipse(in:CGRect(x:96,y:406-i*138,width:50,height:50))
    }
    let navigation = ZoomImage(clip:viewport,image:context.makeImage()!)
    precondition(navigation.iconTarget(rail) == nil)
    for i in 0..<3 {
        let link = rail.offsetBy(dx:0,dy:CGFloat(i)*138)
        precondition(navigation.iconTarget(link,zoom:2.4) == link)
    }
    precondition(navigation.iconTarget(rail.offsetBy(dx:250,dy:0),zoom:2.4) == nil)
    precondition(navigation.iconTarget(rail.offsetBy(dx:0,dy:69),zoom:2.4) == nil)
    // At the bottom edge a filled circular button is cut off, but its symbol is visible.
    let round = CGRect(x:viewport.minX+61,y:viewport.maxY-84,width:120,height:120)
    context.setFillColor(gray:1,alpha:1)
    context.fillEllipse(in:CGRect(x:61,y:-36,width:120,height:120))
    context.setStrokeColor(gray:0,alpha:1)
    context.strokeEllipse(in:CGRect(x:101,y:4,width:40,height:40))
    let atEdge = ZoomImage(clip:viewport,image:context.makeImage()!)
    precondition(atEdge.iconTarget(round,zoom:2.4) == round.intersection(viewport))
    precondition(atEdge.iconTarget(round.offsetBy(dx:0,dy:50),zoom:2.4) == nil)
    let moving = sample(1,icon:true,motion:true)
    let regions = [partial,CGRect(x:viewport.minX+30,y:viewport.minY+30,width:120,height:20)]
    precondition(glyph.signature != moving.signature)
    precondition(glyph.signature(in:regions) == moving.signature(in:regions))
    precondition(glyph.signature(in:regions) != image.signature(in:regions))
    // A missed caption in a column of wide links still has a leading icon.
    let row = CGRect(x:rail.midX-69,y:rail.minY+276,width:560,height:138)
    let above = row.offsetBy(dx:0,dy:-138)
    let topRow = row.offsetBy(dx:0,dy:-276)
    let square = CGRect(x:row.minX,y:row.minY,width:138,height:138)
    precondition(navigation.rowIconTarget(row,zoom:2.4,verifiedRows:[above,topRow]) == square)
    precondition(navigation.rowIconTarget(row,zoom:2.4,verifiedRows:[above,above]) == nil)
    precondition(navigation.rowIconTarget(row,zoom:2.4,verifiedRows:[above,topRow.offsetBy(dx:80,dy:0)]) == nil)
    precondition(image.rowIconTarget(row,zoom:2.4,verifiedRows:[above,topRow]) == nil)
    var history = ZoomHistory(keys:[])
    history.update(10,in:"123/456/",pinched:true)
    let restored = ZoomHistory(keys:history.keys)
    precondition(restored.areas(in:"123/456/") == [10])
    precondition(restored.areas(in:"123/567/").isEmpty && restored.areas(in:nil).isEmpty)
    history.update(10,in:"123/456/",pinched:false)
    precondition(history.keys.isEmpty)
    for i in 0..<10 { history.update(CFHashCode(i),in:"a/",pinched:true) }
    precondition(history.keys.count == 8 && !history.areas(in:"a/").contains(0))
    print("Wide navigation rows and browser session zoom history OK")
    // A pinch can leave both AX frames at 1x. No gesture means no screen check.
    var stale = ZoomPage(content:viewport,viewport:viewport,pinched:true)!
    let top = CGRect(x:-920,y:370,width:120,height:20)
    let bottom = CGRect(x:-950,y:500,width:180,height:20)
    stale.addText("첫 번째 제목",top)
    stale.addText("두 번째 제목",bottom)
    stale.controls = [Hint(element:window,frame:top,title:"첫 번째 제목",webRole:"AXLink")]
    let unchanged = [ZoomPage.Text("첫 번째 제목",top),ZoomPage.Text("두 번째 제목",bottom)]
    precondition(stale.alignment(unchanged)?.scale == 1)
    let enlarged = [ZoomPage.Text("첫 번째 제목",CGRect(x:-760,y:475,width:300,height:50)),
                    ZoomPage.Text("두 번째 제목",CGRect(x:-835,y:800,width:450,height:50))]
    precondition(stale.alignment([enlarged[0]]) == nil)
    precondition(stale.alignment([enlarged[0],unchanged[1]]) == nil)
    let measured = stale.alignment(enlarged)!
    precondition(measured.scale == 2.5 && measured.offset == CGPoint(x:80,y:60))
    let verified = stale.corrected(screen,image:image,visible:enlarged,match:measured)
    precondition(verified.count == 1 && verified[0].center == CGPoint(x:590,y:340))
    precondition(verified[0].proof?.original == top)
    print("Gesture-gated scale recovery, stale AX bounds and zoom reset OK")
    print("Zoomed navigation links, clipped buttons, menu triggers and unrelated motion OK")
    print("Wrapped text, UTF-16 range scaling and blank icon rejection OK")
    print("Pinch zoom, pan, clipping, ambiguous text and changed pixels OK")
}
