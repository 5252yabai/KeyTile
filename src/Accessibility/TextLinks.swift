import AppKit

// A range is relative to the original AX text, in UTF-16 units. Only keep the
// links for this invocation, never the terminal contents or a cached AX result.
struct TextLink: Equatable {
    let url: URL
    let range: NSRange
    var frame: CGRect?
    var signature: Int?
    var followedBySpace = true

    var isPreview: Bool { range.location == NSNotFound }

    static func webURL(_ raw: String) -> URL? {
        guard raw.utf16.count <= 4096, !raw.contains("\\"), raw.rangeOfCharacter(from:.whitespacesAndNewlines.union(.controlCharacters)) == nil,
              let url = URL(string:raw), let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil,
              ["http","https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        return url
    }

    private static let pattern = try! NSRegularExpression(
        pattern:#"(?<![\p{L}\p{N}_])https?://[^\s<>"'`“”‘’「」『』\p{Cc}\p{Cf}]+"#,options:.caseInsensitive)

    // Keep balanced URL components, including IPv6 literals. An unmatched
    // closing bracket ends the address even when immediately followed by text.
    private static func address(in candidate: String) -> Substring {
        var closing = [Character]()
        var raw = candidate[...]
        scan: for i in candidate.indices {
            switch candidate[i] {
            case "(": closing.append(")")
            case "[": closing.append("]")
            case "{": closing.append("}")
            case "（": closing.append("）")
            case ")","]","}","）","】":
                guard closing.popLast() == candidate[i] else {
                    raw = candidate[..<i]
                    break scan
                }
            default: break
            }
        }
        while let last = raw.last, ".,;:!?。，…".contains(last) { raw.removeLast() }
        return raw
    }

    static func extract(_ text: String, offset: Int = 0) -> [TextLink] {
        guard text.contains("://") else { return [] }
        var found = [TextLink]()
        let source = text as NSString
        var cursor = 0
        while cursor < source.length && !Task.isCancelled {
            let remaining = NSRange(location:cursor,length:source.length-cursor)
            guard let match = pattern.firstMatch(in:text,options:.withTransparentBounds,range:remaining) else { break }
            let raw = address(in:source.substring(with:match.range))
            let length = raw.utf16.count
            // Another link may immediately follow the closing bracket.
            cursor = match.range.location + length
            guard let url = webURL(String(raw)) else { continue }
            let space = cursor == source.length || UnicodeScalar(source.character(at:cursor)).map {
                CharacterSet.whitespacesAndNewlines.contains($0)
            } == true
            found.append(TextLink(url:url,range:NSRange(location:offset+match.range.location,length:length),
                                  followedBySpace:space))
        }
        return Array(found.suffix(100))
    }
}

struct TextLinks {
    let element: AXUIElement
    let items: [TextLink]

    // A full-buffer range can include scrollback. Search a bounded suffix and
    // discard a possibly truncated first line. Prefer the actual viewport.
    private static let limit = 65536
    static func suffix(_ text: String) -> (String,Int)? {
        let length = text.utf16.count
        guard length > limit else { return (text,0) }
        let tail = (text as NSString).substring(from:length-limit)
        guard let newline = tail.firstIndex(of:"\n") else { return nil }
        let suffix = String(tail[tail.index(after:newline)...])
        return (suffix,length-suffix.utf16.count)
    }

    private static func read(_ element: AXUIElement) -> (String,Int)? {
        var range = CFRange()
        guard let value = Hint.attribute(element,kAXVisibleCharacterRangeAttribute),
              CFGetTypeID(value) == AXValueGetTypeID(),
              AXValueGetValue(value as! AXValue,.cfRange,&range) else {
            return (Hint.attribute(element,kAXValueAttribute) as? String).flatMap(suffix)
        }
        guard range.location >= 0, range.length > 0, range.length <= Int.max-range.location else { return nil }
        // Some terminals count grapheme clusters but slice in UTF-16. A full
        // range read after an emoji can silently truncate the last URL.
        if range.location == 0,
           Hint.attribute(element,kAXNumberOfCharactersAttribute) as? Int == range.length,
           let text = Hint.attribute(element,kAXValueAttribute) as? String {
            return suffix(text)
        }
        let skipped = max(0,range.length-limit)
        range.location += skipped
        range.length -= skipped
        var result: CFTypeRef?
        let text: String
        if let param = AXValueCreate(.cfRange,&range),
           AXUIElementCopyParameterizedAttributeValue(element,kAXStringForRangeParameterizedAttribute as CFString,
                                                       param,&result) == .success,
           let fragment = result as? String {
            text = fragment
        } else {
            // Some text views expose a visible range and value but no range reader.
            guard let raw = Hint.attribute(element,kAXValueAttribute) as? String,
                  let slice = Range(NSRange(location:range.location,length:range.length),in:raw) else { return nil }
            text = String(raw[slice])
        }
        if skipped == 0 { return (text,range.location) }
        guard let newline = text.firstIndex(of:"\n") else { return nil }
        let start = text.index(after:newline)
        return (String(text[start...]),range.location+text[..<start].utf16.count)
    }

    private static func focusedArea(_ scope: HintScope) -> AXUIElement? {
        let app = AXUIElementCreateApplication(scope.pid)
        AXUIElementSetMessagingTimeout(app,0.08)
        guard let area = Hint.related(app,kAXFocusedUIElementAttribute),
              Hint.attribute(area,kAXRoleAttribute) as? String == kAXTextAreaRole,
              Hint.attribute(area,kAXSubroleAttribute) as? String != kAXSecureTextFieldSubrole,
              let window = Hint.related(area,kAXWindowAttribute), CFEqual(window,scope.window) else { return nil }
        // Web content already has its own click targets and zoom handling.
        var parent = area
        for _ in 0..<24 {
            guard let next = Hint.related(parent,kAXParentAttribute) else { return nil }
            if CFEqual(next,window) { return area }
            if Hint.attribute(next,kAXRoleAttribute) as? String == "AXWebArea" { return nil }
            parent = next
        }
        return nil
    }

    static func resolve(_ matches: [TextLink], clip: CGRect, screen: CGRect,
                        bounds: (CFRange) -> CGRect?) -> [TextLink] {
        var placed = [TextLink]()
        for var link in matches {
            if Task.isCancelled { return [] }
            guard let rect = bounds(CFRange(location:link.range.location,length:link.range.length)),
                  rect.height <= 64, rect != clip else { continue }
            let visible = rect.intersection(clip)
            guard visible.width >= 3, visible.height >= 3 else { continue }
            link.frame = visible.offsetBy(dx:-screen.minX,dy:-screen.minY)
            placed.append(link)
        }
        return placed
    }

    var hints: [Hint] {
        items.compactMap { item in
            guard let frame = item.frame else { return nil }
            // Label history may outlive the overlay. Keep the URL out of it.
            let identity = "url/\(item.url.hashValue)/\(item.range.location)/\(frame.minY)/\(frame.minX)"
            return Hint(element:element,frame:frame,title:"",identifier:identity,textLink:item)
        }
    }

    static func scan(_ scope: HintScope, switchedAt: ContinuousClock.Instant? = nil) async -> TextLinks? {
        guard let (links,clip) = await readLinks(scope,isolation:scope.axIsolation) else { return nil }
        guard let clip else { return links }
        guard CGPreflightScreenCaptureAccess() else { return nil }
        // Newly activated windows can still be animating while AX already
        // reports their final geometry. Only defer the pixel comparison.
        if let switchedAt, ContinuousClock.now < switchedAt + .milliseconds(160) {
            try? await Task.sleep(until:switchedAt + .milliseconds(160),clock:.continuous)
        }
        guard !Task.isCancelled, let shot = await ZoomImage.capture(clip,in:scope),
              let locator = LinkPosition(shot.image) else { return nil }
        let local = clip.offsetBy(dx:-scope.screen.minX,dy:-scope.screen.minY)
        var candidates = locator.locate(links.items,in:local)
        if var preview = GhosttyPreview(scope,area:links.element,clip:clip) {
            for frame in locator.underlines(in:local) {
                guard !Task.isCancelled else { return nil }
                guard !candidates.contains(where:{ $0.frame?.intersects(frame) == true }),
                      let url = await preview.url(at:frame) else { continue }
                candidates.append(TextLink(url:url,range:NSRange(location:NSNotFound,length:0),frame:frame))
            }
        }
        let positioned = candidates.compactMap { item -> TextLink? in
            guard let frame = item.frame,
                  let signature = shot.signature(in:[frame.offsetBy(dx:scope.screen.minX,dy:scope.screen.minY)]) else { return nil }
            var verified = item
            verified.signature = signature
            return verified
        }
        return positioned.isEmpty ? nil : TextLinks(element:links.element,items:positioned)
    }

    private static func readLinks(_ scope: HintScope, isolation: isolated (any Actor)?) -> (TextLinks,CGRect?)? {
        guard !Task.isCancelled, let area = focusedArea(scope),
              let frame = Hint.bounds(area), frame.intersects(scope.screen),
              let (text,offset) = read(area), !Task.isCancelled else { return nil }
        let matches = TextLink.extract(text,offset:offset)
        guard !matches.isEmpty || GhosttyPreview.supported(scope.pid) else { return nil }
        var names: CFArray?
        let supported = AXUIElementCopyParameterizedAttributeNames(area,&names) == .success &&
            (names as? [String])?.contains(kAXBoundsForRangeParameterizedAttribute) == true
        let clip = frame.intersection(scope.screen)
        if !supported {
            // A repeated address has one pattern, even if it appears in many rows.
            var seen = Set<URL>()
            let candidates = matches.reversed().filter { seen.insert($0.url).inserted }
            return (TextLinks(element:area,items:candidates),clip)
        }
        let placed = resolve(matches,clip:clip,screen:scope.screen) { Hint.rangeBounds(area,$0) }
        return placed.isEmpty ? nil : (TextLinks(element:area,items:placed),nil)
    }

    func contains(_ link: TextLink, in scope: HintScope) async -> Bool {
        guard let frame = link.frame, let (fresh,clip) = await Self.readLinks(scope,isolation:scope.axIsolation),
              CFEqual(element,fresh.element) else { return false }
        guard let signature = link.signature else { return fresh.items.contains(link) }
        let region = frame.offsetBy(dx:scope.screen.minX,dy:scope.screen.minY)
        guard let clip, clip.contains(region),
              let shot = await ZoomImage.capture(clip,in:scope),
              shot.signature(in:[region]) == signature else { return false }
        if link.isPreview {
            guard var preview = GhosttyPreview(scope,area:element,clip:clip) else { return false }
            return await preview.url(at:frame) == link.url
        }
        return fresh.items.contains(where:{ $0.url == link.url && $0.range == link.range })
    }
}
