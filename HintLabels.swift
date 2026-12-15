import AppKit

// Keep label slots independently of the short-lived scan cache. A slot never
// stores the frame or action to execute: those always come from the new scan.
struct HintLabels {
    private struct Snapshot {
        let scope: HintScope
        let slots: [Hint.Identity:Int]
    }
    private var recent = [Snapshot]()

    mutating func assign(_ hints: [Hint], in scope: HintScope, preview: Bool, twoKeys: Bool) -> [String]? {
        let capacity = twoKeys ? Hint.limit : Hint.alphabet.count
        let previous = recent.first { $0.scope == scope }?.slots.filter { $0.value < capacity } ?? [:]
        let identities = hints.prefix(Hint.limit).map(\.identity)
        if identities.isEmpty { return [] }
        let present = Set(identities)
        let reserved = Set(previous.values)
        // A preview must leave room for known controls that haven't arrived yet.
        // Only the final pass may recycle a departed control's slot.
        var available = (0..<capacity).filter { !reserved.contains($0) }
        if !preview {
            available += previous.filter { !present.contains($0.key) }.values.sorted()
        }
        var free = available.makeIterator()
        var next = preview ? previous : [:]
        var codes = [String]()
        for id in identities {
            guard let slot = previous[id] ?? free.next() else { return nil }
            next[id] = slot
            codes.append(Hint.code(slot,total:capacity))
        }
        recent.removeAll { $0.scope == scope }
        recent.insert(Snapshot(scope:scope,slots:next),at:0)
        if recent.count > 8 { recent.removeLast() }
        return codes
    }
}

@MainActor
func checkHintLabels() {
    let canvas = Canvas()
    let screen = CGRect(x:0,y:0,width:1200,height:800)
    canvas.grid = Grid(bounds:screen,columns:4)
    let window = AXUIElementCreateApplication(getpid())
    let scope = HintScope(pid:getpid(),screen:screen,window:window,document:"first")
    var tab = scope
    tab.document = "second"
    let other = HintScope(pid:getpid(),screen:screen,window:AXUIElementCreateSystemWide(),document:"first")
    func button(_ id: Int, _ position: Int) -> Hint {
        // Distinct accessibility objects, all with the same accessible name.
        Hint(element:AXUIElementCreateApplication(pid_t(10000+id)),
             frame:CGRect(x:position%20*45,y:position/20*25,width:40,height:20),title:"Save")
    }
    func keyMap() -> [Hint.Identity:String] {
        let choices = canvas.choices
        precondition(Set(choices.map { $0.0 }).count == choices.count)
        return Dictionary(uniqueKeysWithValues:choices.map { ($0.1.identity,$0.0) })
    }
    let original = (0..<110).map { button($0,$0) }
    let moved = (-5..<110).map { button($0,$0+5) }
    canvas.present(original,in:scope)
    let keys = keyMap()
    canvas.hints = []
    canvas.present(Array(moved.prefix(30)),in:scope,preview:true)
    let early = keyMap()
    canvas.present(moved,in:scope)
    let expanded = keyMap()
    precondition(expanded.count == 115 && keys.allSatisfy { expanded[$0.key] == $0.value })
    precondition(early.allSatisfy { expanded[$0.key] == $0.value })
    precondition(canvas.choices.first { $0.0 == "AA" }?.1.center == moved[5].center)
    canvas.hints = []
    canvas.present(original,in:scope)
    precondition(keyMap() == keys)
    canvas.query = "missing"
    precondition(canvas.choices.isEmpty)
    canvas.query = ""
    precondition(keyMap() == keys)

    let few = Array(original.prefix(29))
    let thirty = Array(original.prefix(30))
    canvas.hints = []
    canvas.present(few,in:scope)
    precondition(keyMap().count == 29 && canvas.choices.allSatisfy { $0.0.count == 1 })
    canvas.present(thirty,in:scope)
    precondition(keyMap().count == 30 && canvas.choices.allSatisfy { $0.0.count == 2 })
    canvas.prefix = "S"
    canvas.present(few,in:scope)
    precondition(canvas.prefix.isEmpty && canvas.choices.allSatisfy { $0.0.count == 2 })
    canvas.hints = []
    canvas.present(few,in:scope)
    precondition(canvas.choices.allSatisfy { $0.0.count == 1 })

    canvas.present(thirty,in:scope)
    canvas.prefix = "A"
    canvas.present(Array(thirty.reversed()),in:tab)
    precondition(canvas.prefix.isEmpty && canvas.choices[0].0 == "AA")
    canvas.prefix = "A"
    canvas.present(thirty,in:other)
    precondition(canvas.prefix.isEmpty && canvas.choices[0].0 == "AA")
    precondition(canvas.choices[0].1.identity != thirty.last!.identity)
    canvas.present(thirty,in:scope)
    canvas.prefix = "A"
    var replaced = thirty
    replaced[0].webArea = window
    canvas.present(replaced,in:scope)
    precondition(canvas.prefix.isEmpty && canvas.choices[0].0 != "AA")
    let full = (0..<Hint.limit).map { button($0,$0) }
    let extra = Hint(element:window,frame:full[0].frame,title:"Find beyond limit")
    canvas.present(full + [extra],in:scope)
    precondition(keyMap().count == Hint.limit)
    canvas.query = "beyond"
    precondition(canvas.choices.count == 1 && canvas.choices[0].1.identity == extra.identity)
    print("Stable labels, delayed results, duplicate titles, key lengths and scope changes OK")
}
