import AppKit

extension Controller {
    func checkTextAreaLinks() async {
        let window = NSWindow(contentRect:CGRect(x:0,y:0,width:520,height:180),
                              styleMask:[.titled],backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false
        window.center()
        let text = NSTextView(frame:window.contentView!.bounds)
        text.string = "한글 🐦 (https://example.org/link)로\n다음 줄"
        window.contentView = text
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(text)
        defer { window.close() }
        text.layoutManager?.ensureLayout(for:text.textContainer!)
        window.displayIfNeeded()
        await Task.yield()
        guard let screen = window.screen, let focused = Hint.focusedWindow(getpid()) else {
            preconditionFailure("Missing test editor")
        }
        let scope = HintScope(pid:getpid(),screen:CGRect(origin:quartzPoint(.zero,screen:screen),size:screen.frame.size),
                              window:focused)
        guard let links = await TextLinks.scan(scope), let link = links.items.first else {
            preconditionFailure("Missing text link")
        }
        precondition(link.url.absoluteString == "https://example.org/link" && link.frame != nil)
        let valid = await links.contains(link,in:scope)
        precondition(valid)
        text.string = "한글 🐦 https://example.org/edit"
        let stale = await links.contains(link,in:scope)
        precondition(!stale)
        print("Native text area URL positions and changes verified")
    }
}
