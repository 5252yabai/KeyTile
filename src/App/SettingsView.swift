import SwiftUI

struct SettingsView: View {
    @ObservedObject var icons: IconSettings
    @ObservedObject var shortcuts: Shortcuts
    let openAccessibility: () -> Void
    @State private var canClick = false
    @State private var canCapture = false

    var body: some View {
        VStack(alignment:.leading,spacing:0) {
            DesktopPreview(menuBar:icons.menuBar,dock:icons.dock)
                .padding(.bottom,16)
            group {
                toggle("메뉴 막대에 표시",symbol:"menubar.rectangle",value:$icons.menuBar)
                Divider().padding(.leading,42)
                toggle("Dock에 표시",symbol:"dock.rectangle",value:$icons.dock)
            }

            HStack {
                Text("단축키").font(.headline)
                Spacer()
                Button("기본값 복원") { shortcuts.restore() }
                    .buttonStyle(.link).font(.callout)
                    .accessibilityLabel("단축키 기본값 복원")
            }
            .padding(.top,18).padding(.bottom,8)
            group {
                shortcut(.hints,symbol:"cursorarrow.click")
                Divider().padding(.leading,42)
                shortcut(.grid,symbol:"square.grid.3x3")
                Divider().padding(.leading,42)
                shortcut(.scroll,symbol:"arrow.up.arrow.down")
            }
            Group {
                if let error = shortcuts.error {
                    Text(error).foregroundStyle(.red)
                } else if shortcuts.recording != nil {
                    Text("새 단축키를 누르세요. Esc로 취소합니다.")
                } else {
                    Text("아이콘 없이 설정 열기  \(shortcuts.label(.grid))  →  ⌘,")
                }
            }
            .font(.callout).foregroundStyle(.secondary)
            .lineLimit(1).minimumScaleFactor(0.85).frame(height:18)
            .padding(.top,7).padding(.leading,3)

            Text("권한").font(.headline).padding(.top,16).padding(.bottom,8)
            group {
                permission("손쉬운 사용","클릭 대상 선택 및 스크롤",symbol:"accessibility",allowed:canClick,
                           action:openAccessibility)
                if #available(macOS 14, *) {
                    Divider().padding(.leading,42)
                    permission("화면 기록","격자 확대, 웹페이지 및 텍스트 링크 위치 확인",symbol:"record.circle",allowed:canCapture) {
                        if !canCapture { _ = CGRequestScreenCaptureAccess() }
                        NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
                    }
                }
            }
        }
        .padding(20)
        .frame(width:422)
        .fixedSize()
        .background(Color(nsColor:.windowBackgroundColor))
        .onAppear { refreshPermissions() }
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in
            refreshPermissions()
        }
    }

    private func refreshPermissions() {
        canClick = AXIsProcessTrusted() && CGPreflightPostEventAccess()
        canCapture = CGPreflightScreenCaptureAccess()
    }

    private func group<Rows: View>(@ViewBuilder rows: () -> Rows) -> some View {
        VStack(spacing:0,content:rows)
            .background(.quaternary.opacity(0.45),in:RoundedRectangle(cornerRadius:11))
            .overlay(RoundedRectangle(cornerRadius:11).strokeBorder(.quaternary))
    }

    private func toggle(_ title: String, symbol: String, value: Binding<Bool>) -> some View {
        Toggle(isOn:value) {
            HStack(spacing:10) {
                Image(systemName:symbol).frame(width:20).foregroundStyle(.secondary)
                Text(title)
                Spacer()
            }
        }
        .toggleStyle(.switch)
        .padding(.horizontal,12).frame(height:44)
    }

    private func shortcut(_ action: ShortcutAction, symbol: String) -> some View {
        let recording = shortcuts.recording == action
        return HStack(spacing:10) {
            Image(systemName:symbol).frame(width:20).foregroundStyle(.secondary)
            Text(action.title)
            Spacer()
            if action == .scroll && shortcuts[action] != nil && !recording {
                Button { shortcuts.disableScroll() } label: {
                    Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain).accessibilityLabel("스크롤 단축키 해제").help("스크롤 단축키 해제")
            }
            Button { shortcuts.record(action) } label: {
                Text(recording ? "키 입력…" : (shortcuts[action]?.label ?? "미지정"))
                    .fontWeight(.medium).frame(minWidth:80)
            }
            .buttonStyle(.bordered)
            .overlay(RoundedRectangle(cornerRadius:6).stroke(recording ? Color.accentColor : .clear,lineWidth:2))
            .accessibilityLabel("\(action.title) 단축키")
            .accessibilityValue(recording ? "키 입력 대기 중" : (shortcuts[action]?.label ?? "미지정"))
            .help("클릭한 뒤 새 단축키를 누르세요")
        }
        .padding(.horizontal,12).frame(height:40)
    }

    private func permission(_ title: String, _ detail: String, symbol: String, allowed: Bool,
                            action: @escaping () -> Void) -> some View {
        Button(action:action) {
            HStack(spacing:10) {
                Image(systemName:symbol).font(.system(size:15)).frame(width:20).foregroundStyle(.secondary)
                VStack(alignment:.leading,spacing:2) {
                    Text(title)
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if allowed {
                    Image(systemName:"checkmark.circle.fill").foregroundStyle(.green)
                        .accessibilityLabel("허용됨")
                } else {
                    Text("설정 열기").font(.callout).foregroundColor(.accentColor)
                }
                Image(systemName:"arrow.up.forward").font(.caption).foregroundStyle(.secondary)
            }
            .padding(.horizontal,12).frame(height:56).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("시스템 설정에서 \(title) 열기")
    }
}

// A miniature desktop, drawn locally without capturing the user's screen.
private struct DesktopPreview: View {
    let menuBar: Bool
    let dock: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing:0) {
            HStack(spacing:9) {
                Image(systemName:"apple.logo")
                Spacer()
                if menuBar, let bird = NSImage(named:"YodakaTemplate") {
                    Image(nsImage:bird).renderingMode(.template).resizable().frame(width:16,height:16)
                        .transition(.scale.combined(with:.opacity))
                }
                Image(systemName:"wifi")
                Image(systemName:"battery.100")
                Text("9:41").fontWeight(.medium)
            }
            .font(.system(size:11)).foregroundStyle(.white)
            .padding(.horizontal,12).frame(height:24).background(.black.opacity(0.19))
            Spacer()
            HStack(spacing:5) {
                tile("folder.fill",.blue)
                tile("safari.fill",.cyan)
                if dock {
                    Image(nsImage:NSApp.applicationIconImage).resizable().frame(width:32,height:32)
                        .transition(.scale.combined(with:.opacity))
                }
                tile("music.note",.pink)
                tile("gearshape.fill",.gray)
            }
            .padding(.horizontal,7).frame(height:38)
            .background(.white.opacity(0.26),in:RoundedRectangle(cornerRadius:11))
            .overlay(RoundedRectangle(cornerRadius:11).strokeBorder(.white.opacity(0.35)))
            .padding(.bottom,8)
        }
        .frame(height:126)
        .background {
            LinearGradient(colors:[Color(red:0.11,green:0.14,blue:0.36),Color(red:0.51,green:0.49,blue:0.81),
                                   Color(red:1,green:0.72,blue:0.56)],startPoint:.top,endPoint:.bottom)
            Dusk()
        }
        .clipShape(RoundedRectangle(cornerRadius:13))
        .animation(reduceMotion ? nil : .easeInOut(duration:0.18),value:dock)
        .animation(reduceMotion ? nil : .easeInOut(duration:0.18),value:menuBar)
        .accessibilityHidden(true)
    }

    private func tile(_ symbol: String, _ color: Color) -> some View {
        Image(systemName:symbol).font(.system(size:15)).foregroundStyle(.white)
            .frame(width:26,height:26).background(color.gradient,in:RoundedRectangle(cornerRadius:6))
    }

    private struct Dusk: View {
        var body: some View {
            SwiftUI.Canvas { context,size in
                let w = size.width, h = size.height
                context.fill(Path(ellipseIn:CGRect(x:w*0.72,y:50,width:27,height:27)),
                             with:.color(Color(red:1,green:0.92,blue:0.75)))
                for (x,y,r) in [(0.09,0.32,1.7),(0.21,0.41,1.2),(0.29,0.24,2.1),
                                (0.42,0.36,1.6),(0.59,0.28,1.1),(0.86,0.33,1.4)] {
                    context.fill(Path(ellipseIn:CGRect(x:w*x,y:h*y,width:r,height:r)),with:.color(.white.opacity(0.8)))
                }
                for i in 0..<3 {
                    let y = [h*0.58,h*0.78,h*0.69][i]
                    var ridge = Path()
                    ridge.move(to:CGPoint(x:0,y:y))
                    ridge.addCurve(to:CGPoint(x:w,y:[h*0.65,h*0.47,h*0.83][i]),
                                   control1:CGPoint(x:w*0.36,y:[h*0.35,h*0.82,h*0.72][i]),
                                   control2:CGPoint(x:w*0.53,y:[h,h*0.72,h*1.26][i]))
                    ridge.addLine(to:CGPoint(x:w,y:h))
                    ridge.addLine(to:CGPoint(x:0,y:h))
                    ridge.closeSubpath()
                    context.fill(ridge,with:.color(Color(red:0.08,green:0.11,blue:0.29).opacity([0.34,0.68,0.9][i])))
                }
            }
        }
    }
}
