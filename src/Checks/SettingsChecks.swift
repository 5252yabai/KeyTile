import AppKit

extension Controller {
    func checkSettings() {
        let name = "yodaka.check.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName:name)!
        defer { defaults.removePersistentDomain(forName:name) }
        let settings = IconSettings(defaults:defaults)
        precondition(settings.menuBar && settings.dock)
        settings.onChange = { self.setMenuBarVisible($0.menuBar) }
        for (menuBar,dock) in [(true,false),(false,false),(false,true),(true,true)] {
            if settings.menuBar != menuBar { settings.menuBar = menuBar }
            if settings.dock != dock { settings.dock = dock }
            precondition((item != nil) == menuBar)
            if let item {
                precondition(item.button?.image?.isTemplate == true)
                precondition(item.button?.action == #selector(toggleStatusMenu(_:)))
                precondition(statusMenu?.collectionBehavior.contains([.fullScreenAuxiliary,.canJoinAllApplications]) == true)
                precondition(statusMenu?.styleMask.contains(.nonactivatingPanel) == true)
            }
            let saved = IconSettings(defaults:defaults)
            precondition(saved.menuBar == menuBar && saved.dock == dock)
        }
        item?.button?.performClick(nil)
        precondition(statusMenu?.isVisible == true)
        item?.button?.performClick(nil)
        precondition(statusMenu?.isVisible == false)
        setMenuBarVisible(false)
        var opened = false
        let overlay = Overlay()
        overlay.openSettings = { opened = true }
        let event = NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:.command,timestamp:0,
                                     windowNumber:overlay.windowNumber,context:nil,characters:",",
                                     charactersIgnoringModifiers:",",isARepeat:false,keyCode:43)!
        precondition(overlay.performKeyEquivalent(with:event) && opened)
        print("Independent menu bar and Dock preferences OK")
    }

    func checkSettingsSelection() async {
        showSettings()
        guard let window = settingsWindow else { preconditionFailure("Missing settings window") }
        defer { panel.orderOut(nil); window.close() }
        for _ in 0..<50 {
            if window.isMainWindow && NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid() { break }
            try? await Task.sleep(for:.milliseconds(20))
        }
        shortcuts.record(.grid)
        let escape = NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:0,
                                      windowNumber:window.windowNumber,context:nil,characters:"\u{1B}",
                                      charactersIgnoringModifiers:"\u{1B}",isARepeat:false,keyCode:53)!
        NSApp.sendEvent(escape)
        precondition(shortcuts.recording == nil && window.isVisible)
        let settings = Hint.focusedWindow(getpid())
        toggleHints()
        await scan?.value
        precondition(panel.isKeyWindow && canvas.hintMode && settings != nil && hintScope?.window == settings)
        let controls = canvas.hints.filter { $0.frame.width > 20 }
        precondition(controls.count >= 3 && controls.allSatisfy { $0.isLocal && $0.usesPress })
        print("Settings controls remain selectable while the overlay has key focus")
    }
}
