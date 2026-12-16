import AppKit
import Carbon

enum ShortcutAction: String, CaseIterable {
    case hints, grid, scroll
    var title: String {
        switch self {
        case .hints: "클릭 대상 선택"
        case .grid: "영역 선택"
        case .scroll: "스크롤"
        }
    }
    var standard: Shortcut {
        let code: Int = switch self {
        case .hints: kVK_ANSI_E
        case .grid: kVK_ANSI_G
        case .scroll: kVK_ANSI_J
        }
        return Shortcut(code:UInt16(code),flags:[.control,.command])
    }
}

struct Shortcut: Hashable {
    static let signature: OSType = 0x4B54494C
    static let mask: NSEvent.ModifierFlags = [.control,.option,.shift,.command]
    let code: UInt16
    let flags: NSEvent.ModifierFlags

    init(code: UInt16, flags: NSEvent.ModifierFlags) {
        self.code = code
        self.flags = flags.intersection(Self.mask)
    }

    // Modifier bits start above the 16-bit physical key code. A registration
    // follows the combination even when restoring all actions at once.
    var id: UInt32 { UInt32(flags.rawValue) | UInt32(code) }

    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    init?(saved: UInt32) {
        self.init(code:UInt16(truncatingIfNeeded:saved),flags:.init(rawValue:UInt(saved)))
        guard id == saved, validationError == nil else { return nil }
    }

    private static let functionKeys: [UInt16] = [122,120,99,118,96,97,98,100,101,109,103,111,105,107,113,106,64,79,80,90]
    private static let names: [UInt16:String] = {
        var names: [UInt16:String] = [
            18:"1",19:"2",20:"3",21:"4",23:"5",22:"6",26:"7",28:"8",25:"9",29:"0",
            24:"=",27:"-",30:"]",33:"[",39:"'",42:"\\",50:"`",49:"Space",36:"↩",48:"⇥",
            51:"⌫",117:"⌦",123:"←",124:"→",125:"↓",126:"↑",115:"↖",119:"↘",116:"⇞",121:"⇟"
        ]
        for (code,key) in zip(codes.joined(),rows.joined()) { names[code] = String(key) }
        for (i,code) in functionKeys.enumerated() { names[code] = "F\(i+1)" }
        return names
    }()

    var validationError: String? {
        guard Self.names[code] != nil else { return "지원하지 않는 키입니다. 다른 키를 누르세요." }
        if flags == .command && [kVK_ANSI_Comma,kVK_ANSI_Q,kVK_ANSI_W,kVK_ANSI_H,kVK_ANSI_M].contains(Int(code)) {
            return "\(label)은 앱 메뉴에서 사용 중입니다. 다른 키를 누르세요."
        }
        if flags.intersection([.control,.option,.command]).isEmpty && !Self.functionKeys.contains(code) {
            return "⌃, ⌥, ⌘ 중 하나와 키를 조합하거나 기능 키를 누르세요."
        }
        return nil
    }

    var label: String {
        var text = ""
        if flags.contains(.control) { text += "⌃" }
        if flags.contains(.option) { text += "⌥" }
        if flags.contains(.shift) { text += "⇧" }
        if flags.contains(.command) { text += "⌘" }
        return text + (Self.names[code] ?? "?")
    }

    static func register(_ key: Shortcut) -> (() -> Void)? {
        var modifiers = 0
        if key.flags.contains(.control) { modifiers |= controlKey }
        if key.flags.contains(.option) { modifiers |= optionKey }
        if key.flags.contains(.shift) { modifiers |= shiftKey }
        if key.flags.contains(.command) { modifiers |= cmdKey }
        var ref: EventHotKeyRef?
        let keyID = EventHotKeyID(signature:signature,id:key.id)
        guard RegisterEventHotKey(UInt32(key.code),UInt32(modifiers),keyID,GetApplicationEventTarget(),0,&ref) == noErr,
              let ref else { return nil }
        return { UnregisterEventHotKey(ref) }
    }
}

@MainActor
final class Shortcuts: ObservableObject {
    typealias Register = (Shortcut) -> (() -> Void)?
    private static let standard = Dictionary(uniqueKeysWithValues:ShortcutAction.allCases.map { ($0,$0.standard) })
    private let defaults: UserDefaults
    private let storageKey = "globalShortcuts"
    private var register: Register?
    private var releases: [Shortcut:() -> Void] = [:]
    @Published private var bindings = standard
    @Published private(set) var recording: ShortcutAction?
    @Published private(set) var error: String?
    var onChange: (() -> Void)?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        guard let saved = defaults.dictionary(forKey:storageKey) else { return }
        var loaded = Self.standard
        for action in [ShortcutAction.hints,.grid] {
            guard let id = saved[action.rawValue] as? UInt32, let key = Shortcut(saved:id) else { return }
            loaded[action] = key
        }
        guard loaded[.hints] != loaded[.grid] else { return }
        // Older preferences have only two keys. A saved zero explicitly disables scrolling.
        if let id = saved["scroll"] as? UInt32 { loaded[.scroll] = Shortcut(saved:id) }
        if loaded[.scroll] == loaded[.hints] || loaded[.scroll] == loaded[.grid] {
            loaded[.scroll] = nil
        }
        bindings = loaded
    }

    func start(register: @escaping Register = Shortcut.register) {
        self.register = register
        for key in bindings.values where releases[key] == nil { releases[key] = register(key) }
        reportUnavailable()
    }

    subscript(_ action: ShortcutAction) -> Shortcut? { bindings[action] }

    func disableScroll() {
        var next = bindings
        next[.scroll] = nil
        apply(next,actions:[])
    }

    func label(_ action: ShortcutAction) -> String {
        guard let key = bindings[action] else { return "미지정" }
        return register != nil && releases[key] == nil ? "등록 실패" : key.label
    }

    func shouldPreload(_ flags: NSEvent.ModifierFlags) -> Bool {
        guard let key = bindings[.hints] else { return false }
        return key.flags.rawValue.nonzeroBitCount >= 2 && key.flags == flags.intersection(Shortcut.mask)
            && releases[key] != nil
    }

    func action(for id: UInt32) -> ShortcutAction? {
        bindings.first { $0.value.id == id && releases[$0.value] != nil }?.key
    }

    func record(_ action: ShortcutAction?) {
        recording = action
        error = nil
        if action == nil { reportUnavailable() }
    }

    func receive(_ key: Shortcut) {
        guard let action = recording else { return }
        if key.code == kVK_Escape { record(nil); return }
        if let reason = key.validationError {
            error = reason
            return
        }
        if let other = bindings.first(where:{ $0.key != action && $0.value == key }) {
            error = "‘\(other.key.title)’에 사용 중입니다. 다른 키를 누르세요."
            return
        }
        var next = bindings
        next[action] = key
        apply(next,actions:[action])
    }

    func restore() {
        recording = nil
        apply(Self.standard,actions:ShortcutAction.allCases)
    }

    private func apply(_ next: [ShortcutAction:Shortcut], actions: [ShortcutAction]) {
        guard let register else { error = "단축키를 등록할 수 없습니다."; return }
        // Reserve all new keys first so a failed reset leaves the old keys working.
        var acquired: [Shortcut:() -> Void] = [:]
        for action in actions {
            let key = next[action]!
            guard releases[key] == nil else { continue }
            guard let release = register(key) else {
                for undo in acquired.values { undo() }
                error = "\(key.label) 등록 실패. 다른 단축키를 사용해 주세요."
                return
            }
            acquired[key] = release
        }
        for key in releases.keys where !next.values.contains(key) {
            releases.removeValue(forKey:key)?()
        }
        releases.merge(acquired) { _, new in new }
        bindings = next
        var saved = Dictionary(uniqueKeysWithValues:next.map { ($0.key.rawValue,$0.value.id) })
        if next[.scroll] == nil { saved["scroll"] = 0 }
        defaults.set(saved,forKey:storageKey)
        record(nil)
        onChange?()
    }

    private func reportUnavailable() {
        guard register != nil else { return }
        let missing = bindings.values.filter { releases[$0] == nil }.map(\.label)
        if !missing.isEmpty { error = "\(missing.joined(separator:", ")) 등록 실패. 단축키를 다시 지정하세요." }
    }
}
