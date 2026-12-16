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
