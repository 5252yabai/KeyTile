import AppKit
import QuartzCore

// Drop missed frames instead of replaying late input or animation steps.
@MainActor
final class DisplayFrames: NSObject {
    let ticks: AsyncStream<TimeInterval>
    private let continuation: AsyncStream<TimeInterval>.Continuation
    private var invalidate: (() -> Void)?

    init(screen: NSScreen) {
        (ticks,continuation) = AsyncStream.makeStream(bufferingPolicy:.bufferingNewest(1))
        super.init()
        if #available(macOS 14, *) {
            let link = screen.displayLink(target:self,selector:#selector(displayFrame(_:)))
            link.add(to:.main,forMode:.common)
            invalidate = { link.invalidate() }
        } else {
            let timer = Timer(timeInterval:1.0/60,target:self,selector:#selector(frame(_:)),userInfo:nil,repeats:true)
            RunLoop.main.add(timer,forMode:.common)
            invalidate = { timer.invalidate() }
        }
    }

    @available(macOS 14, *)
    @objc private func displayFrame(_ link: CADisplayLink) {
        continuation.yield(link.targetTimestamp)
    }

    @objc private func frame(_ timer: Timer) {
        continuation.yield(CACurrentMediaTime())
    }

    func stop() {
        invalidate?()
        invalidate = nil
        continuation.finish()
    }
}
