import AppKit

func checkTextLinks() {
    checkTerminalLabels()
    let commit = "https://github.com/5252yabai/yodaka/commit/cfe7bbf"
    for phrase in ["cfe7bbf (\(commit))로 푸시했습니다.", "\(commit))to", "[\(commit)]에서", "‘\(commit)’으로"] {
        let parsed = TextLink.extract(phrase)
        precondition(parsed.count == 1 && parsed[0].url.absoluteString == commit)
        precondition((phrase as NSString).substring(with:parsed[0].range) == commit)
    }
    let nested = "https://example.org/문서_(A_(B))?tag=(예시)"
    let linked = TextLink.extract("🐦 [문서](\(nested))에서 [다음](\(commit))으로")
    precondition(linked.map(\.url) == [URL(string:nested)!,URL(string:commit)!])
    let address = "https://example.org/a_(b)?x=1&v=2#fragment"
    let text = "🔗 한글 (\(address)).\n\(address) <http://localhost:3000/test>."
    let matches = TextLink.extract(text,offset:34)
    precondition(matches.map(\.url.absoluteString) == [address,address,"http://localhost:3000/test"])
    for link in matches {
        let range = NSRange(location:link.range.location-34,length:link.range.length)
        precondition((text as NSString).substring(with:range) == link.url.absoluteString)
    }
    precondition(TextLink.extract("file:///tmp/a javascript:foo ssh://localhost https://user:pass@example.org").isEmpty)
    precondition(TextLink.extract("plain text without links").isEmpty)
    for value in ["file:///tmp/test","ssh://localhost","https://a:b@example.org","text https://example.org"] {
        precondition(TextLink.webURL(value) == nil)
    }
    precondition(TextLink.webURL("https://example.org/PR-123")?.path == "/PR-123")
    let last = "https://example.com/a?q=123"
    let history = "https://example.com/" + String(repeating:"a",count:66000) + "\n🐦 " + last
    let (tail,offset) = TextLinks.suffix(history)!
    let recent = TextLink.extract(tail,offset:offset)
    precondition(recent.count == 1 && recent[0].url.absoluteString == last)
    precondition((history as NSString).substring(with:recent[0].range) == last)
    let screen = CGRect(x:-1400,y:24,width:1400,height:900)
    let clipped = CGRect(x:-1300,y:100,width:1100,height:600)
    precondition(TextLinks.resolve(matches,clip:clipped,screen:screen) { _ in nil }.isEmpty)
    let positioned = TextLinks.resolve(matches,clip:clipped,screen:screen) { range in
        if range.location == matches[0].range.location { return CGRect(x:-1400,y:130,width:320,height:24) }
        if range.location == matches[1].range.location { return nil }
        return CGRect(x:-1250,y:950,width:130,height:22)
    }
    precondition(positioned.count == 1 && positioned[0].frame == CGRect(x:100,y:106,width:220,height:24))
    let source = AXUIElementCreateApplication(700000)
    let inline = TextLinks(element:source,items:positioned)
    precondition(inline.hints.map(\.textLink) == positioned)
    precondition(TextLinks(element:source,items:matches).hints.isEmpty)
    print("URL extraction, UTF-16, visible text labels and ambiguous positions OK")
}

// Draw a single line with fixed cell origins. No screen capture or user text.
private func checkTerminalLabels() {
    let commit = "https://github.com/5252yabai/yodaka/commit/cfe7bbf"
    let urls = TextLink.extract("https://example.org/old\n(\(commit))로")
    let context = CGContext(data:nil,width:1100,height:100,bitsPerComponent:8,bytesPerRow:0,
                            space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGImageAlphaInfo.none.rawValue)!
    let font = CTFontCreateWithName("Menlo" as CFString,31,nil)
    context.setFillColor(gray:1,alpha:1)
    let clip = CGRect(x:40,y:10,width:550,height:50)
    func locate(_ links: [TextLink]) -> [TextLink] {
        LinkPosition(context.makeImage()!)!.locate(links,in:clip)
    }
    precondition(locate(urls).isEmpty)
    let title = "Draft PR #12345"
    for (i,c) in title.utf16.enumerated() {
        var char = c, glyph = CGGlyph()
        var point = CGPoint(x:40+i*19,y:30)
        precondition(CTFontGetGlyphsForCharacters(font,&char,&glyph,1))
        CTFontDrawGlyphs(font,&glyph,&point,1,context)
    }
    let line = CGRect(x:40,y:25,width:title.count*19,height:2)
    context.fill(line)
    context.fill(line.offsetBy(dx:400,dy:0))
    let candidates = LinkPosition(context.makeImage()!)!.underlines(in:clip)
    precondition(candidates.count == 1 && candidates[0].contains(CGPoint(x:130,y:40)))
    context.setFillColor(gray:0,alpha:1)
    context.fill(CGRect(x:0,y:0,width:1100,height:100))
    context.setFillColor(gray:1,alpha:1)
    for (i,c) in "(\(commit))".utf16.enumerated() {
        var char = c, glyph = CGGlyph()
        var point = CGPoint(x:40+i*19,y:30)
        precondition(CTFontGetGlyphsForCharacters(font,&char,&glyph,1))
        CTFontDrawGlyphs(font,&glyph,&point,1,context)
    }
    let placed = locate(urls)
    precondition(placed.count == 1 && placed.first?.url == urls.last?.url)
    let frame = placed[0].frame!
    precondition(abs(frame.minX-70) < 3 && abs(frame.midY-40) < 4 && frame.width == 475)
    let ambiguous = TextLink.extract("(\(commit)) (\(commit.replacingOccurrences(of:"7",with:"8")))")
    precondition(locate(ambiguous).isEmpty)
    precondition(locate(TextLink.extract("https://github.com/5252yabai")).isEmpty)
}
