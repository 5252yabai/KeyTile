import SwiftUI

// A regular (Dock) app's NSMenu can open behind another app's full-screen Space.
// Keep the menu on the clicked display without activating yodaka over the target.
final class StatusMenu: NSPanel {
    struct Command {
        let title: String
        let shortcut: String
        let action: () -> Void
    }

    private final class Selection: ObservableObject {
        @Published var index: Int?
    }

    private let selection = Selection()
    private let commands: [Command]
    private weak var anchor: NSStatusBarButton?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init(commands: [Command]) {
        self.commands = commands
        super.init(contentRect:.zero,styleMask:[.nonactivatingPanel,.borderless],backing:.buffered,defer:false)
        level = .popUpMenu
        collectionBehavior = [.moveToActiveSpace,.fullScreenAuxiliary,.canJoinAllApplications,.transient]
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        animationBehavior = .none
        let view = NSHostingView(rootView:Contents(commands:commands,selection:selection) { [weak self] in
            self?.choose($0)
        })
        contentView = view
        setContentSize(view.fittingSize)
    }

    func toggle(from button: NSStatusBarButton) {
        if isVisible { orderOut(nil); return }
        guard let bar = button.window else { return }
        let rect = bar.convertToScreen(button.convert(button.bounds,to:nil))
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where:{ $0.frame.contains(mouse) }) ?? bar.screen else { return }
        let bounds = screen.frame
        let barBottom = bounds.maxY - NSStatusBar.system.thickness
        let x = bounds.intersects(rect) ? rect.midX : mouse.x
        let y = bounds.intersects(rect) ? min(rect.minY,barBottom) : barBottom
        let left = min(max(bounds.minX+5,x-frame.width/2),bounds.maxX-frame.width-5)
        setFrameTopLeftPoint(NSPoint(x:left,y:y-4))
        anchor = button
        selection.index = nil
        button.highlight(true)
        makeKeyAndOrderFront(nil)
    }

    override func orderOut(_ sender: Any?) {
        anchor?.highlight(false)
        anchor = nil
        super.orderOut(sender)
    }

    override func resignKey() {
        super.resignKey()
        if isVisible { orderOut(nil) }
    }

    private func choose(_ index: Int) {
        orderOut(nil)
        commands[index].action()
    }

    override func keyDown(with event: NSEvent) {
        let n = commands.count
        switch event.keyCode {
        case 53: orderOut(nil)
        case 125: selection.index = ((selection.index ?? -1)+1) % n
        case 126: selection.index = ((selection.index ?? 0)+n-1) % n
        case 36,49,76:
            if let index = selection.index { choose(index) }
        default: super.keyDown(with:event)
        }
    }

    private struct Contents: View {
        let commands: [Command]
        @ObservedObject var selection: Selection
        let choose: (Int) -> Void

        var body: some View {
            VStack(spacing:1) {
                ForEach(commands.indices,id:\.self) { i in
                    if i >= commands.count - 2 { Divider().padding(.horizontal,7).padding(.vertical,3) }
                    let selected = selection.index == i
                    Button { choose(i) } label: {
                        HStack(spacing:24) {
                            Text(commands[i].title)
                            Spacer(minLength:0)
                            Text(commands[i].shortcut).opacity(selected ? 1 : 0.65)
                        }
                        .padding(.horizontal,10).frame(height:27).contentShape(Rectangle())
                        .foregroundStyle(selected ? Color.white : Color.primary)
                        .background(selected ? Color.accentColor : .clear,in:RoundedRectangle(cornerRadius:6))
                    }
                    .buttonStyle(.plain)
                    .onHover { inside in
                        if inside { selection.index = i }
                        else if selected { selection.index = nil }
                    }
                }
            }
            .padding(5).frame(minWidth:210).fixedSize()
            .background(.regularMaterial,in:RoundedRectangle(cornerRadius:11))
            .overlay(RoundedRectangle(cornerRadius:11).strokeBorder(.quaternary))
        }
    }
}
