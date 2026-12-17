import AppKit

extension Controller {
    func check() {
        precondition(NSImage(named:"YodakaTemplate")?.size == NSSize(width:18,height:18))
        checkSettings()
        var g = Grid(bounds:CGRect(x:0,y:0,width:1920,height:1080))
        for (r, last) in [35,41,44].enumerated() {
            precondition(g.select(UInt16(last)))
            precondition(abs(g.rect.maxX - 1920) < 0.001 && g.rect.minY == CGFloat(r*360))
            precondition(g.count == 4)
            g.history.removeAll()
        }
        g.select(44)
        precondition(g.rect.maxX == 1920 && g.rect.maxY == 1080)
        g.select(12)
        precondition(g.rect.minY == 720 && g.rect.height == 120 && g.rect.width == 48)
        g.move(5000,-5000)
        precondition(g.center == CGPoint(x:1919,y:0))
        let screen = NSScreen.screens[0]
        show(screen)
        precondition(panel.isKeyWindow && panel.isVisible && panel.isOnActiveSpace && canvas.bounds == canvas.grid.bounds)
        precondition(quartzPoint(.zero,screen:screen) == .zero)
        func press(_ code: UInt16, _ flags: NSEvent.ModifierFlags = []) {
            panel.sendEvent(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:flags,timestamp:0,windowNumber:panel.windowNumber,context:nil,characters:code == 36 ? "\r" : "",charactersIgnoringModifiers:code == 36 ? "\r" : "",isARepeat:false,keyCode:code)!)
        }
        press(46)
        precondition(canvas.grid.history == [Grid(bounds:canvas.bounds).cell(2,6)])
        press(51)
        precondition(canvas.grid.count == 10)
        precondition(rows.allSatisfy { $0.count == 10 } && Set(codes.flatMap { $0 }).count == 30)
        for code: UInt16 in [33,30,39] { press(code) }
        precondition(canvas.grid.history.isEmpty)
        press(12)
        for code: UInt16 in [18,19,20] {
            press(code)
            precondition(canvas.grid.count == 4 && canvas.grid.history.count == 1)
        }
        press(1)
        precondition(canvas.grid.history.count == 2)
        press(51)
        precondition(canvas.grid.history.count == 1)
        precondition(panel.animationBehavior == .none)
        let cell = canvas.grid.cell(2,1)
        let expected = quartzPoint(CGPoint(x:cell.midX,y:cell.midY),screen:screen)
        let sample = NSImage(size:screen.frame.size)
        sample.lockFocus()
        NSColor.blue.setFill()
        canvas.bounds.fill()
        NSColor.red.setFill()
        let h = canvas.bounds.height
        CGRect(x:0,y:h*5/6,width:canvas.bounds.width,height:h/6).fill()
        sample.unlockFocus()
        canvas.snapshot = sample
        let bitmap = canvas.bitmapImageRepForCachingDisplay(in:canvas.bounds)!
        canvas.cacheDisplay(in:canvas.bounds,to:bitmap)
        let top = bitmap.colorAt(x:bitmap.pixelsWide*47/100,y:bitmap.pixelsHigh*40/100)!.usingColorSpace(.sRGB)!
        let bottom = bitmap.colorAt(x:bitmap.pixelsWide*47/100,y:bitmap.pixelsHigh*60/100)!.usingColorSpace(.sRGB)!
        precondition(top.redComponent > 0.9 && bottom.blueComponent > 0.9)
        press(7,.control)
        precondition(!panel.isVisible && checkedPoint == expected && canvas.snapshot == nil)
        show(screen)
        press(12); press(7,.shift)
        precondition(panel.isVisible)
        press(36)
        precondition(!panel.isVisible && checkedPoint == expected)
        toggle()
        precondition(panel.isOnActiveSpace && panel.isVisible)
        press(53)
        precondition(!panel.isVisible)
        let element = AXUIElementCreateSystemWide()
        func sampleHint(_ x: CGFloat,_ y: CGFloat,_ title: String) -> Hint {
            Hint(element:element,frame:CGRect(x:x-10,y:y-8,width:20,height:16),title:title)
        }
        for role in ["AXLink","AXButton","AXCheckBox","AXPopUpButton","AXTextField"] {
            precondition(Hint.webControl(role))
        }
        for role in ["AXRow","AXStaticText","AXGroup","AXCell"] {
            precondition(!Hint.webControl(role))
        }
        precondition(Hint.webControl("AXRow",subrole:"AXOutlineRow"))
        let start = ContinuousClock.now
        var retry = Hint.WebRetry(start:start)
        precondition(retry.due == start + .milliseconds(2))
        precondition(retry.retryAfterMiss() && retry.due == start + .milliseconds(4))
        precondition(retry.retryAfterMiss() && retry.due == start + .milliseconds(10))
        precondition(!retry.retryAfterMiss())
        var groupRetry = Hint.WebRetry(groupStart:start)
        precondition(groupRetry.due == start + .milliseconds(2))
        precondition(groupRetry.retryAfterMiss() && groupRetry.due == start + .milliseconds(7))
        precondition(groupRetry.retryAfterMiss() && groupRetry.due == start + .milliseconds(20))
        precondition(!groupRetry.retryAfterMiss())
        let row = Hint(element:element,frame:CGRect(x:20,y:30,width:200,height:30),title:"file",webRole:"AXRow")
        let link = Hint(element:element,frame:CGRect(x:40,y:32,width:40,height:20),title:"file",webRole:"AXLink")
        precondition(Hint.unique([row]).count == 1)
        let targets = Hint.unique([row,link,link])
        precondition(targets.count == 1 && targets[0].webRole == "AXLink")
        for count in [1,Hint.alphabet.count,Hint.alphabet.count+1,Hint.limit] {
            let labels = (0..<count).map { Hint.code($0,total:count) }
            precondition(Set(labels).count == count && labels.allSatisfy { $0.count == labels[0].count })
            precondition(labels.joined().allSatisfy { Hint.keys.values.contains($0) && $0 != "/" })
        }
        show(screen,hints:true)
        precondition(Hint.isCandidate(role:kAXGroupRole,semantic:false,press:true))
        precondition(!Hint.isCandidate(role:kAXGroupRole,semantic:false,press:false))
        precondition(!Hint.isCandidate(role:kAXStaticTextRole,semantic:false,press:true))
        let channel = Hint(element:element,frame:row.frame.insetBy(dx:7,dy:0),title:"channel",isPressGroup:true)
        let sidebar = Hint.unique([row,channel])
        precondition(sidebar.count == 1 && sidebar[0].isPressGroup && sidebar[0].usesPress)
        precondition(Hint.unique([row,channel],keeping:[channel]).count == 1)
        let newTab = Hint(element:element,frame:row.frame,title:"+",tabBar:element)
        precondition(newTab.usesPress && !newTab.isTab && !link.usesPress)
        let scope = HintScope(pid:getpid(),screen:screen.frame,window:element)
        let warm = cache.load(scope,preload:true)
        precondition(cache.load(scope,preload:false) == warm)
        precondition(!Hint.isChromiumBrowser(Bundle.main))
        invalidateHints()
        let web = cache.load(scope,preload:false)
        precondition(web != warm && cache.load(scope,preload:false) == web)
        web.cancel()
        let other = HintScope(pid:getpid(),screen:screen.frame.offsetBy(dx:100,dy:0),window:element)
        let moved = cache.load(other,preload:true)
        precondition(moved != warm)
        invalidateHints()
        precondition(moved.isCancelled && cache.load(other,preload:true) != moved)
        let cancelled = cache.load(scope,preload:false)
        cancelled.cancel()
        precondition(cache.load(scope,preload:true) != cancelled)
        invalidateHints()
        warm.cancel()
        let many = (0..<35).map { sampleHint(CGFloat($0*16+15),150,"Item \($0)") }
        let layoutBounds = CGRect(x:0,y:0,width:900,height:520)
        func layoutBadges(_ hints: [Hint]) -> [CGRect] {
            let result = HintLayout(hints,bounds:layoutBounds,guideSize:CGSize(width:300,height:26))
            for (i,box) in result.badges.enumerated() {
                precondition(layoutBounds.contains(box) && !box.intersects(result.guide))
                precondition(!result.badges.prefix(i).contains { $0.intersects(box) })
            }
            return result.badges
        }
        let tabs = (0..<7).map { i in
            Hint(element:element,frame:CGRect(x:6,y:34+i*32,width:224,height:30),title:"Tab",isTab:true)
        }
        let tabBadges = layoutBadges(tabs)
        precondition(zip(tabs,tabBadges).allSatisfy { $0.frame.origin == $1.origin })
        let wideLink = Hint(element:element,frame:CGRect(x:246,y:90,width:580,height:62),title:"Link",webRole:"AXLink")
        let edge = Hint(element:element,frame:CGRect(x:892,y:514,width:8,height:6),title:"Edge")
        let pair = layoutBadges([edge,wideLink])
        precondition(pair[1].origin == wideLink.frame.origin && pair[0].intersects(edge.frame))
        let strip: [Hint] = (0..<12).map { (i: Int) in
            let x = CGFloat(60 + i * 42)
            return sampleHint(x,CGFloat(65 + i % 3),"Menu")
        }
        let badges = layoutBadges(strip)
        precondition(badges.allSatisfy { $0.midY == badges[0].midY })
        precondition(zip(strip,badges).allSatisfy { $0.frame.minX == $1.minX && abs($0.frame.minY-$1.minY) <= 2 })
        precondition(layoutBadges(many).count == many.count)
        print("Top-left hints, sidebar, screen edge and dense layout OK")
        checkHintLabels()
        checkZoomPage()
        let guide = ShortcutGuide(mode:.click,notice:"",onGlass:true)
        let centered = HintLayout.guideFrame(in:layoutBounds,size:guide.size)
        precondition(abs(centered.midX-layoutBounds.midX) <= 0.5)
        let corner = HintLayout.guideFrame(in:layoutBounds,size:guide.size,
                                          targets:[centered.insetBy(dx:guide.size.width/2-5,dy:5)])
        precondition(!corner.contains(CGPoint(x:centered.midX,y:centered.midY)))
        let aim = CGPoint(x:centered.midX,y:centered.midY)
        precondition(!HintLayout.guideFrame(in:layoutBounds,size:guide.size,avoiding:aim).contains(aim))
        func guideFrame() -> CGRect {
            canvas.layoutSubtreeIfNeeded()
            let views = canvas.subviews.compactMap { $0 as? ShortcutGuideView }
            precondition(views.count == 1)
            let view = views[0]
            precondition(!view.isHidden && canvas.bounds.contains(view.destination))
            return view.destination
        }
        func checkExpansion(from compact: CGRect) {
            let expanded = guideFrame()
            precondition(compact.width < 240 && expanded.width > compact.width)
            precondition(expanded.height == compact.height && expanded.minY == compact.minY)
            precondition(abs(expanded.midX-compact.midX) <= 0.5)
        }
        let rect = CGRect(origin:.zero,size:guide.size)
        for name in [NSAppearance.Name.aqua,.darkAqua] {
            let light = name == .aqua
            let pixels = canvas.bitmapImageRepForCachingDisplay(in:rect)!
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep:pixels)
            NSAppearance(named:name)!.performAsCurrentDrawingAppearance {
                (light ? NSColor.white : NSColor.black).setFill()
                rect.fill()
                guide.draw(in:rect)
            }
            NSGraphicsContext.restoreGraphicsState()
            let y = pixels.pixelsHigh/2
            let row = (0..<pixels.pixelsWide).map { pixels.colorAt(x:$0,y:y)!.usingColorSpace(.sRGB)!.greenComponent }
            precondition(light ? row[6] > 0.8 && row.min()! < 0.2 : row[6] < 0.2 && row.max()! > 0.8)
        }
        let target = sampleHint(100,100,"Button")
        canvas.hints = [target]
        for moving in [false,true] {
            canvas.hover = moving
            canvas.layoutSubtreeIfNeeded()
            let patch = target.frame.insetBy(dx:3,dy:3)
            let badge = canvas.bitmapImageRepForCachingDisplay(in:patch)!
            canvas.cacheDisplay(in:patch,to:badge)
            precondition(badge.colorAt(x:1,y:badge.pixelsHigh/2)!.alphaComponent > 0.99)
        }
        canvas.hover = false
        let first = Array(many.prefix(Hint.alphabet.count+1))
        let beforeRemoval = checkedPoint
        canvas.present(first,in:other,preview:true)
        press(1)
        precondition(canvas.prefix == "S")
        canvas.present(Array(first.dropLast()),in:other)
        precondition(canvas.prefix.isEmpty)
        press(0)
        precondition(panel.isVisible && checkedPoint == beforeRemoval && canvas.prefix == "A")
        press(53)
        show(screen,hints:true)
        canvas.loading = true
        canvas.present(first,in:scope,preview:true)
        press(0); press(1)
        precondition(!panel.isVisible && checkedPoint == first[1].center && !canvas.loading)
        show(screen,hints:true)
        canvas.loading = true
        canvas.present(first,in:scope,preview:true)
        precondition(canvas.choices[0].0 == "AA")
        press(0)
        let above = sampleHint(300,70,"Later")
        canvas.present(Hint.unique([above] + many,keeping:first),in:scope)
        canvas.loading = false
        precondition(canvas.hints.count == many.count+1 && canvas.hints[first.count].title == "Later")
        precondition(canvas.choices[1].1.title == many[1].title)
        precondition(layoutBadges(canvas.hints)[first.count].midY < 100)
        canvas.present(many,in:scope)
        precondition(canvas.prefix == "A" && canvas.choices.count == Hint.alphabet.count)
        precondition(canvas.choices[1].0 == "AS" && canvas.choices.allSatisfy { $0.0.hasPrefix("A") })
        press(51)
        precondition(canvas.prefix == "A")
        press(53)
        show(screen,hints:true)
        canvas.present(many,in:scope)
        press(49)
        precondition(canvas.hover && canvas.prefix.isEmpty)
        press(1); press(0)
        precondition(!panel.isVisible && checkedPoint == many[Hint.alphabet.count].center)
        precondition(!canvas.hover && canvas.hints.isEmpty)
        show(screen)
        press(12)
        let point = canvas.grid.center
        let save = sampleHint(point.x+6,point.y,"저장")
        let outside = sampleHint(canvas.bounds.midX,canvas.bounds.midY,"Save As")
        canvas.hints = [outside,save]
        precondition(canvas.snap?.center == save.center)
        press(124)
        precondition(canvas.snap == nil)
        press(51)
        precondition(canvas.grid.history.count == 1 && canvas.snap?.center == save.center)
        press(36)
        precondition(checkedPoint == save.center)
        show(screen)
        press(12)
        canvas.hints = [outside,save]
        press(44); press(51)
        precondition(canvas.hintMode && canvas.choices.count == 1)
        press(0)
        precondition(!panel.isVisible && checkedPoint == save.center)
        show(screen,hints:true)
        canvas.hints = many
        let compact = guideFrame()
        canvas.loading = true
        canvas.hints = []
        precondition(guideFrame() == compact)
        canvas.hints = many
        canvas.loading = false
        precondition(guideFrame() == compact)
        press(0); press(44,.shift)
        precondition(canvas.showsDetails)
        checkExpansion(from:compact)
        precondition(panel.isVisible && canvas.prefix == "A" && canvas.choices.count == Hint.alphabet.count)
        press(44)
        precondition(!canvas.showsDetails && guideFrame() == compact)
        press(49); press(51)
        precondition(canvas.hintMode && canvas.hover && canvas.prefix == "A")
        press(49); press(1,.shift)
        precondition(!panel.isVisible && checkedPoint == many[1].center)
        show(screen,hints:true)
        fallback("대상 없음")
        precondition(!canvas.hintMode && canvas.grid.history.isEmpty)
        press(44)
        precondition(canvas.grid.rect.maxX == canvas.bounds.maxX)
        press(53)
        show(screen,hints:true)
        var inlineURL = TextLink.extract("https://example.org/label")[0]
        inlineURL.frame = CGRect(x:140,y:60,width:220,height:20)
        canvas.hints = [save] + TextLinks(element:save.element,items:[inlineURL]).hints
        canvas.layoutSubtreeIfNeeded()
        precondition(canvas.choices.map { $0.0 } == ["A","S"] && canvas.choices[1].1.textLink == inlineURL)
        press(44); press(18); press(36); press(125)
        precondition(panel.isVisible && canvas.hintMode && canvas.choices.count == 2)
        press(49)
        precondition(canvas.hover && canvas.choices[1].1.textLink == inlineURL)
        press(51)
        precondition(canvas.hintMode && canvas.hover)
        press(49); press(51)
        precondition(canvas.hintMode && !canvas.hover && canvas.choices.count == 2)
        press(53)
        print("Hints, prefix selection, scoped selection, snap and fallback OK")
        print("Grid, display and panel keys OK")
        show(screen)
        let session = ScrollSession()
        let region = ScrollTarget(scope:HintScope(pid:0,screen:screen.frame,window:element),focus:nil,
                                  element:element,frame:canvas.bounds,point:.zero,windowBounds:screen.frame)
        session.targets = [region,region]
        scrolling = session
        canvas.scroll = ScrollDisplay(frame:canvas.bounds,count:2)
        let scrollingGuide = guideFrame()
        precondition(scrollingGuide.height == compact.height && scrollingGuide.maxY == compact.maxY)
        canvas.scroll = ScrollDisplay()
        precondition(guideFrame() == scrollingGuide)
        canvas.scroll = ScrollDisplay(frame:canvas.bounds,count:2)
        precondition(guideFrame() == scrollingGuide)
        canvas.notice = "스크롤할 창을 찾지 못했습니다"
        press(44,.shift)
        precondition(!canvas.showsDetails && guideFrame().height == compact.height)
        canvas.notice = ""
        press(5); press(44,.shift)
        precondition(canvas.showsDetails)
        checkExpansion(from:scrollingGuide)
        press(5)
        precondition(session.movement == nil)
        for flags: NSEvent.ModifierFlags in [[], .shift] {
            press(38,flags)
            session.motion.release(38)
            var distance: Int32 = 0
            for _ in 0..<15 { distance += session.motion.tick(elapsed:1.0/60) }
            precondition(distance == -60 && !session.motion.moving)
            session.stop()
        }
        for state: ScrollTarget.State in [.paused,.ready(nil)] {
            press(38)
            guard case .paused = applyScrollState(state,elapsed:.milliseconds(200),session:session)
                else { preconditionFailure() }
            precondition(scrolling === session && panel.isVisible && session.movement == nil)
            press(40)
            precondition(session.motion.held == 40)
        }
        press(38)
        precondition(session.motion.held == 38)
        panel.sendEvent(NSEvent.keyEvent(with:.keyUp,location:.zero,modifierFlags:[],timestamp:0,
                                         windowNumber:panel.windowNumber,context:nil,characters:"j",
                                         charactersIgnoringModifiers:"j",isARepeat:false,keyCode:38)!)
        precondition(session.motion.held == nil)
        press(48)
        precondition(session.index == 1 && canvas.scroll?.index == 1 && session.movement == nil)
        press(48,.shift)
        precondition(session.index == 0)
        press(5)
        precondition(session.movement == nil)
        press(5)
        precondition(session.movement != nil)
        press(48)
        precondition(session.movement == nil)
        press(5,.shift)
        precondition(session.movement != nil)
        press(125)
        toggleHints()
        precondition(scrolling == nil && session.movement == nil && canvas.hintMode && canvas.choices.isEmpty)
        precondition(!canvas.showsDetails && guideFrame().height == compact.height)
        print("Shared shortcut guide, details, input preservation and collision avoidance OK")
        scrolling = session
        canvas.hintMode = false
        toggle()
        precondition(scrolling == nil && panel.isVisible && !canvas.hintMode)
        scrolling = session
        press(53)
        precondition(!panel.isVisible && scrolling == nil)
        print("Scroll overlay key release, pane cycling, switching and cancellation OK")
        Task { @MainActor in
            await checkSettingsSelection()
            await checkTextAreaLinks()
            NSApp.terminate(nil)
        }
    }
}
