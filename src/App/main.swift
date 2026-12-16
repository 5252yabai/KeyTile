import AppKit

#if SCAN_TESTS
await checkScan()
#else
let app = NSApplication.shared
let controller = MainActor.assumeIsolated { Controller() }
app.delegate = controller
app.run()
#endif
