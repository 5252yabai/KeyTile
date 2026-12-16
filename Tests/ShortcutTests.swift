import AppKit

@MainActor
func checkShortcuts() {
    let name = "yodaka.shortcuts.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName:name)!
    defer { defaults.removePersistentDomain(forName:name) }
    let keys = Shortcuts(defaults:defaults)
    let hints = keys[.hints]!, grid = keys[.grid]!, scroll = keys[.scroll]!
    let custom = Shortcut(code:0,flags:[.option,.shift,.capsLock])
    let f5 = Shortcut(code:96,flags:.function)
    var active = Set<Shortcut>()
    var blocked: Shortcut?
    let register: Shortcuts.Register = { key in
        guard key != blocked, active.insert(key).inserted else { return nil }
        return { precondition(active.remove(key) != nil) }
    }
    keys.start(register:register)
    precondition(hints.label == "⌃⌘E" && grid.label == "⌃⌘G" && active == [hints,grid,scroll])
    precondition(keys.shouldPreload([.control,.command]) && keys.action(for:grid.id) == .grid)
    keys.record(.hints)
    for invalid in [grid,Shortcut(code:0,flags:[]),Shortcut(code:43,flags:.command),Shortcut(code:0,flags:.shift)] {
        keys.receive(invalid)
        precondition(keys.error != nil && keys[.hints] == hints && active == [hints,grid,scroll])
    }
    keys.receive(Shortcut(code:53,flags:[]))
    precondition(keys.error == nil && keys.recording == nil)
    keys.record(.hints)
    keys.receive(custom)
    precondition(custom.label == "⌥⇧A" && keys.action(for:custom.id) == .hints)
    precondition(keys.shouldPreload([.shift,.option]) && !keys.shouldPreload([.control,.command]))
    precondition(keys.action(for:hints.id) == nil && active == [custom,grid,scroll])
    keys.record(.grid)
    keys.receive(hints)
    precondition(keys.action(for:hints.id) == .grid)
    keys.restore()
    precondition(keys.action(for:hints.id) == .hints && active == [hints,grid,scroll])

    keys.record(.hints)
    keys.receive(f5)
    precondition(f5.label == "F5" && !keys.shouldPreload([]))
    keys.record(.grid)
    keys.receive(custom)
    blocked = grid
    keys.record(.grid)
    keys.receive(grid)
    precondition(keys.error != nil && active == [f5,custom,scroll])
    keys.restore()
    precondition(keys.error != nil && active == [f5,custom,scroll])
    let saved = Shortcuts(defaults:defaults)
    precondition(saved[.hints] == f5 && saved[.grid] == custom)
    blocked = nil
    keys.restore()
    precondition(keys.error == nil && active == [hints,grid,scroll])
    precondition(Shortcuts(defaults:defaults)[.grid] == grid)

    // An unavailable key at launch must not disable the other action.
    defaults.set(["hints":grid.id,"grid":grid.id],forKey:"globalShortcuts")
    let retry = Shortcuts(defaults:defaults)
    precondition(retry[.hints] == hints)
    active.removeAll()
    blocked = hints
    retry.start(register:register)
    precondition(retry.error != nil && active == [grid,scroll] && !retry.shouldPreload([.control,.command]))
    blocked = nil
    retry.record(.hints)
    retry.receive(hints)
    precondition(retry.error == nil && active == [hints,grid,scroll])
    precondition(scroll.label == "⌃⌘J" && retry.action(for:scroll.id) == .scroll)
    retry.disableScroll()
    precondition(active == [grid,hints] && Shortcuts(defaults:defaults)[.scroll] == nil)
    retry.record(.scroll)
    retry.receive(grid)
    precondition(retry.error != nil && retry[.scroll] == nil)
    retry.receive(f5)
    precondition(retry.action(for:f5.id) == .scroll && Shortcuts(defaults:defaults)[.scroll] == f5)
    defaults.set(["hints":custom.id,"grid":grid.id],forKey:"globalShortcuts")
    let migrated = Shortcuts(defaults:defaults)
    precondition(migrated[.hints] == custom && migrated[.grid] == grid && migrated[.scroll] == scroll)
    defaults.set(["hints":custom.id,"grid":scroll.id],forKey:"globalShortcuts")
    let conflict = Shortcuts(defaults:defaults)
    precondition(conflict[.hints] == custom && conflict[.grid] == scroll && conflict[.scroll] == nil)
    print("Shortcut recording, persistence, conflicts, rollback and reset OK")
}
