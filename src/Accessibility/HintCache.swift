import AppKit

struct HintScope: Equatable {
    let pid: pid_t
    let screen: CGRect
    let window: AXUIElement
    var document: String? = nil

    // Local AX calls can synchronously invoke AppKit and SwiftUI on the caller's thread.
    var axIsolation: (any Actor)? { pid == getpid() ? MainActor.shared : nil }

    static func current(pid: pid_t, screen: CGRect) async -> HintScope? {
        await read(pid:pid,screen:screen,isolation:pid == getpid() ? MainActor.shared : nil)
    }

    private static func read(pid: pid_t, screen: CGRect, isolation: isolated (any Actor)?) -> HintScope? {
        guard let window = Hint.focusedWindow(pid) else { return nil }
        return HintScope(pid:pid,screen:screen,window:window,document:Hint.document(window))
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.pid == rhs.pid && lhs.screen == rhs.screen && lhs.document == rhs.document && CFEqual(lhs.window,rhs.window)
    }
}

// Keep the gesture gate across yodaka updates without saving URLs or page content.
// A matching hash only requests verification. It never authorizes a click.
struct ZoomHistory {
    private(set) var keys: [String]

    static func session(_ pid: pid_t) -> String? {
        guard let start = NSRunningApplication(processIdentifier:pid)?.launchDate else { return nil }
        return "\(pid)/\(start.timeIntervalSince1970.bitPattern)/"
    }

    func areas(in session: String?) -> Set<CFHashCode> {
        guard let session else { return [] }
        return Set(keys.compactMap { key in
            key.hasPrefix(session) ? CFHashCode(key.dropFirst(session.count)) : nil
        })
    }

    mutating func update(_ area: CFHashCode, in session: String, pinched: Bool) {
        let key = session + String(area)
        keys.removeAll { $0 == key }
        if pinched { keys.insert(key,at:0) }
        keys = Array(keys.prefix(8))
    }
}

@MainActor
final class HintCache {
    private final class Preview {
        var latest: [Hint]?
        var show: (([Hint]) -> Void)?
    }
    private var entry: (scope: HintScope, task: Task<HintScan?,Never>, preview: Preview)?
    private var preloadLimit: Task<Void,Never>?
    private var expiry: Task<Void,Never>?
    private var observer: AXObserver?

    private static let historyKey = "zoomedWebAreas"
    private var history = ZoomHistory(keys:UserDefaults.standard.stringArray(forKey:HintCache.historyKey) ?? [])
    private var locating: Task<Void,Never>?

    private var lastMagnification: (pid: pid_t, time: ContinuousClock.Instant)?

    func magnified(at point: CGPoint, pid: pid_t) {
        let now = ContinuousClock.now
        if let lastMagnification, lastMagnification.pid == pid, now-lastMagnification.time < .milliseconds(180) { return }
        lastMagnification = (pid,now)
        locating?.cancel()
        locating = Task {
            guard let area = await Hint.webArea(at:point,pid:pid), !Task.isCancelled else { return }
            remember(area)
        }
    }

    private func record(_ area: AXUIElement, pinched: Bool) {
        var pid: pid_t = 0
        guard AXUIElementGetPid(area,&pid) == .success, let session = ZoomHistory.session(pid) else { return }
        let old = history.keys
        history.update(CFHash(area),in:session,pinched:pinched)
        if old != history.keys { UserDefaults.standard.set(history.keys,forKey:Self.historyKey) }
    }

    func remember(_ area: AXUIElement) {
        record(area,pinched:true)
    }

    func resetZoom(_ area: AXUIElement) {
        record(area,pinched:false)
        invalidate()
    }

    // Invalidation drops reuse, but must not cancel a scan already serving a panel.
    private var requested = false

    func invalidate() {
        preloadLimit?.cancel()
        preloadLimit = nil
        expiry?.cancel()
        expiry = nil
        if !requested { entry?.task.cancel() }
        entry = nil
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(),AXObserverGetRunLoopSource(observer),.commonModes)
            self.observer = nil
        }
    }

    func load(_ scope: HintScope, preload: Bool, preview: (([Hint]) -> Void)? = nil) -> Task<HintScan?,Never> {
        if let entry, entry.scope == scope, !entry.task.isCancelled {
            if !preload {
                preloadLimit?.cancel()
                requested = true
                entry.preview.show = preview
                if let latest = entry.preview.latest { preview?(latest) }
            }
            return entry.task
        }
        invalidate()
        watch(scope.pid)
        requested = !preload
        let progress = Preview()
        progress.show = preview
        let task = Task(priority:.userInitiated) {
            defer { progress.latest = nil; progress.show = nil }
            await locating?.value
            let areas = history.keys.isEmpty ? [] : history.areas(in:ZoomHistory.session(scope.pid))
            return await Hint.scan(scope,pinched:areas) { batch in
                guard !Task.isCancelled else { return }
                progress.latest = batch
                progress.show?(batch)
            }
        }
        entry = (scope,task,progress)
        // A modifier-only preload has no panel to request continued scanning.
        if preload {
            preloadLimit = Task { [weak self] in
                try? await Task.sleep(nanoseconds:1_200_000_000)
                guard !Task.isCancelled, self?.entry?.task == task, self?.requested == false else { return }
                self?.invalidate()
            }
        }
        expiry = Task { [weak self] in
            let result = await task.value
            guard !Task.isCancelled else { return }
            self?.preloadLimit?.cancel()
            if let result, !result.hints.isEmpty && result.pages.isEmpty {
                try? await Task.sleep(nanoseconds:1_500_000_000)
            }
            if !Task.isCancelled { self?.invalidate() }
        }
        return task
    }

    private func watch(_ pid: pid_t) {
        guard pid != getpid() else { return }
        var newObserver: AXObserver?
        guard AXObserverCreate(pid,{ _,_,_,context in
            guard let context else { return }
            let cache = Unmanaged<HintCache>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { cache.invalidate() }
        },&newObserver) == .success, let newObserver else { return }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app,0.12)
        for name in [kAXFocusedWindowChangedNotification,kAXFocusedUIElementChangedNotification,
                     kAXWindowMovedNotification,kAXWindowResizedNotification,kAXLayoutChangedNotification,
                     kAXSelectedChildrenChangedNotification,kAXValueChangedNotification] {
            AXObserverAddNotification(newObserver,app,name as CFString,Unmanaged.passUnretained(self).toOpaque())
        }
        CFRunLoopAddSource(CFRunLoopGetMain(),AXObserverGetRunLoopSource(newObserver),.commonModes)
        observer = newObserver
    }
}
