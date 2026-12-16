import AppKit
import SwiftUI

@MainActor
final class IconSettings: ObservableObject {
    private let defaults: UserDefaults
    var onChange: ((IconSettings) -> Void)?

    @Published var menuBar: Bool {
        didSet {
            defaults.set(menuBar,forKey:"showInMenuBar")
            onChange?(self)
        }
    }
    @Published var dock: Bool {
        didSet {
            defaults.set(dock,forKey:"showInDock")
            onChange?(self)
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults:["showInMenuBar":true,"showInDock":true])
        menuBar = defaults.bool(forKey:"showInMenuBar")
        dock = defaults.bool(forKey:"showInDock")
    }
}

extension Controller {
    func configureMenus() {
        let main = NSMenu()
        let app = NSMenu(title:"yodaka")
        main.addItem(withTitle:"yodaka",action:nil,keyEquivalent:"").submenu = app
        app.addItem(withTitle:"설정…",action:#selector(showSettings),keyEquivalent:",").target = self
        app.addItem(.separator())
        app.addItem(withTitle:"yodaka 숨기기",action:#selector(NSApplication.hide(_:)),keyEquivalent:"h")
        app.addItem(withTitle:"yodaka 종료",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        let window = NSMenu(title:"윈도우")
        main.addItem(withTitle:"윈도우",action:nil,keyEquivalent:"").submenu = window
        window.addItem(withTitle:"최소화",action:#selector(NSWindow.performMiniaturize(_:)),keyEquivalent:"m")
        window.addItem(withTitle:"닫기",action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        NSApp.mainMenu = main

        icons.onChange = { [weak self] in self?.applyIcons($0) }
        applyIcons(icons)
    }

    func applyIcons(_ icons: IconSettings) {
        setMenuBarVisible(icons.menuBar)
        // Launch as an agent so a hidden Dock icon doesn't flash at startup.
        let policy: NSApplication.ActivationPolicy = icons.dock ? .regular : .accessory
        guard NSApp.activationPolicy() != policy else { return }
        let wasVisible = settingsWindow?.isVisible == true
        NSApp.setActivationPolicy(policy)
        if wasVisible { showSettings() }
    }

    func setMenuBarVisible(_ visible: Bool) {
        if visible && item == nil {
            let status = NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
            let bird = NSImage(named:"YodakaTemplate")
            bird?.isTemplate = true
            bird?.accessibilityDescription = "yodaka"
            status.button?.image = bird ?? NSImage(systemSymbolName:"square.grid.3x3",accessibilityDescription:"yodaka")
            statusMenu = StatusMenu(commands:[
                .init(title:"클릭 대상 선택",shortcut:hintShortcut) { [weak self] in self?.toggleHints() },
                .init(title:"영역 선택",shortcut:shortcut) { [weak self] in self?.toggle() },
                .init(title:"설정…",shortcut:"⌘,") { [weak self] in self?.showSettings() },
                .init(title:"yodaka 종료",shortcut:"⌘Q") { NSApp.terminate(nil) }
            ])
            status.button?.target = self
            status.button?.action = #selector(toggleStatusMenu(_:))
            status.button?.sendAction(on:[.leftMouseDown,.rightMouseDown])
            item = status
        } else if !visible, let item {
            statusMenu?.orderOut(nil)
            statusMenu = nil
            NSStatusBar.system.removeStatusItem(item)
            self.item = nil
        }
    }

    @objc func toggleStatusMenu(_ sender: NSStatusBarButton) {
        if panel.isVisible { panel.orderOut(nil) }
        statusMenu?.toggle(from:sender)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return false
    }

    @objc func showSettings() {
        statusMenu?.orderOut(nil)
        if panel.isVisible { panel.orderOut(nil) }
        if settingsWindow == nil {
            let view = SettingsView(icons:icons,openAccessibility:{ [weak self] in self?.permission() })
            let host = NSHostingController(rootView:view)
            let window = NSWindow(contentViewController:host)
            window.styleMask = [.titled,.closable,.miniaturizable]
            window.title = "yodaka 설정"
            window.isReleasedWhenClosed = false
            window.setContentSize(host.view.fittingSize)
            window.center()
            settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps:true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }
}
