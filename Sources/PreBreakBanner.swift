import Cocoa
import SwiftUI

// MARK: - 休息前悬浮倒计时预热条（Non-Activating Floating Pill）
//
// 解决「到点突然全屏弹出打断思路 & 正在打字被误触取消」的核心痛点：
//   · 提前 5~20 秒（默认 5 秒）在当前活跃屏幕顶部轻柔滑入一个磨砂玻璃胶囊条
//   · 不抢键盘焦点（.nonactivatingPanel），手头正在写的代码/文档照常输入
//   · 一键选择：推迟 2 分 / 推迟 5 分 / 立即开始 / 跳过本轮

enum PreBreakKind {
    case micro
    case long

    var icon: String {
        switch self {
        case .micro: return "leaf.fill"
        case .long:  return "cup.and.saucer.fill"
        }
    }

    var title: String {
        switch self {
        case .micro: return "即将微休息"
        case .long:  return "即将大休息"
        }
    }

    var subtitle: String {
        switch self {
        case .micro: return "15 秒泪膜重涂 · 闭眼远眺"
        case .long:  return "起身走动 · 呼吸放松眼睛"
        }
    }
}

enum PreBreakAction {
    case startNow
    case snooze(minutes: Int)
    case skip
}

private final class PreBreakModel: ObservableObject {
    @Published var remainingSeconds: Int
    let totalSeconds: Int
    let kind: PreBreakKind
    let theme: RestTheme
    let isNightCare: Bool

    init(kind: PreBreakKind, totalSeconds: Int, theme: RestTheme, isNightCare: Bool) {
        self.kind = kind
        self.totalSeconds = max(1, totalSeconds)
        self.remainingSeconds = max(1, totalSeconds)
        self.theme = theme
        self.isNightCare = isNightCare
    }

    var progress: Double {
        Double(remainingSeconds) / Double(totalSeconds)
    }
}

private struct PreBreakPillView: View {
    @ObservedObject var model: PreBreakModel
    let onAction: (PreBreakAction) -> Void

    var body: some View {
        HStack(spacing: 14) {
            // 环形倒计时图标
            ZStack {
                Circle()
                    .stroke(Color.white.opacity(0.14), lineWidth: 3)
                Circle()
                    .trim(from: 0, to: model.progress)
                    .stroke(
                        model.theme.accent.swiftUIColor,
                        style: StrokeStyle(lineWidth: 3, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                    .animation(.linear(duration: 0.95), value: model.remainingSeconds)

                Text("\(model.remainingSeconds)")
                    .font(.system(size: 13, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundColor(.white)
            }
            .frame(width: 36, height: 36)

            // 文案区
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Image(systemName: model.kind.icon)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(model.theme.accent.swiftUIColor)
                    Text(model.kind.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.white)
                    if model.isNightCare {
                        Text("深夜护眼")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundColor(model.theme.accent.swiftUIColor)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(model.theme.accent.swiftUIColor.opacity(0.18))
                            .clipShape(Capsule())
                    }
                }
                Text(model.kind.subtitle)
                    .font(.system(size: 11.5))
                    .foregroundColor(Color.white.opacity(0.68))
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            // 快捷操作按钮
            HStack(spacing: 6) {
                pillButton("+2分", tint: .white.opacity(0.13), fg: .white.opacity(0.9)) {
                    onAction(.snooze(minutes: 2))
                }
                pillButton("+5分", tint: .white.opacity(0.13), fg: .white.opacity(0.9)) {
                    onAction(.snooze(minutes: 5))
                }
                pillButton("立即", tint: model.theme.accent.swiftUIColor.opacity(0.9), fg: Color(white: 0.08)) {
                    onAction(.startNow)
                }
                Button(action: { onAction(.skip) }) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(.white.opacity(0.62))
                        .frame(width: 24, height: 24)
                        .background(Color.white.opacity(0.08))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .help("跳过本次休息")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .frame(width: 504, height: 64)
        .background(
            ZStack {
                VisualEffectBlurView(material: .hudWindow, blendingMode: .behindWindow)
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(model.theme.bgInner.swiftUIColor.opacity(0.76))
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(model.theme.accent.swiftUIColor.opacity(0.35), lineWidth: 1)
            }
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        )
        .shadow(color: Color.black.opacity(0.42), radius: 18, x: 0, y: 10)
    }

    private func pillButton(_ title: String, tint: Color, fg: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: .semibold))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .foregroundColor(fg)
                .padding(.horizontal, 10)
                .padding(.vertical, 5.5)
                .background(tint)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

struct VisualEffectBlurView: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode

    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = material
        v.blendingMode = blendingMode
        v.state = .active
        return v
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
    }
}

final class PreBreakBanner {

    private var panel: NSPanel?
    private var timer: Timer?
    private var model: PreBreakModel?
    private var deadline: Date?
    private var finished = false

    let kind: PreBreakKind
    let leadSeconds: Int
    var onDecision: ((PreBreakAction) -> Void)?

    var isShowing: Bool { panel != nil }

    init(kind: PreBreakKind, leadSeconds: Int) {
        self.kind = kind
        self.leadSeconds = max(3, leadSeconds)
    }

    func present() {
        guard panel == nil else { return }
        finished = false

        let theme = Style.activeTheme
        let m = PreBreakModel(
            kind: kind,
            totalSeconds: leadSeconds,
            theme: theme,
            isNightCare: Style.isNightCareActiveNow
        )
        model = m
        deadline = Date().addingTimeInterval(TimeInterval(leadSeconds))

        let pillSize = NSSize(width: 528, height: 92) // 留阴影外边距
        let targetScreen = activeMouseScreen() ?? NSScreen.main ?? NSScreen.screens.first
        let visible = targetScreen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        let startFrame = NSRect(
            x: visible.midX - pillSize.width / 2,
            y: visible.maxY + 12,
            width: pillSize.width,
            height: pillSize.height
        )
        let endFrame = NSRect(
            x: visible.midX - pillSize.width / 2,
            y: visible.maxY - pillSize.height - 8,
            width: pillSize.width,
            height: pillSize.height
        )

        let p = NSPanel(
            contentRect: startFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isFloatingPanel = true
        p.becomesKeyOnlyIfNeeded = true
        p.level = NSWindow.Level(rawValue: 1100)
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.alphaValue = 0

        let rootView = PreBreakPillView(model: m) { [weak self] action in
            self?.resolve(action)
        }
        .frame(width: pillSize.width, height: pillSize.height)

        let hosting = NSHostingView(rootView: rootView)
        hosting.frame = NSRect(origin: .zero, size: pillSize)
        p.contentView = hosting
        p.orderFrontRegardless()
        panel = p

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.38
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 0.85, 0.36, 1.0)
            p.animator().setFrame(endFrame, display: true)
            p.animator().alphaValue = 1.0
        }

        let t = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func dismiss(animated: Bool = true) {
        timer?.invalidate()
        timer = nil
        finished = true
        onDecision = nil

        guard let p = panel else { return }
        panel = nil
        model = nil

        guard animated else {
            p.orderOut(nil)
            return
        }

        var exitFrame = p.frame
        exitFrame.origin.y += 18
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.24
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            p.animator().setFrame(exitFrame, display: true)
            p.animator().alphaValue = 0
        }, completionHandler: {
            p.orderOut(nil)
        })
    }

    private func tick() {
        guard !finished, let deadline = deadline, let m = model else { return }
        let remain = max(0, Int(ceil(deadline.timeIntervalSinceNow)))
        if remain != m.remainingSeconds {
            m.remainingSeconds = remain
        }
        if remain <= 0 {
            resolve(.startNow)
        }
    }

    private func resolve(_ action: PreBreakAction) {
        guard !finished else { return }
        finished = true
        timer?.invalidate()
        timer = nil
        let cb = onDecision
        onDecision = nil
        dismiss(animated: true)
        cb?(action)
    }

    private func activeMouseScreen() -> NSScreen? {
        let loc = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(loc, $0.frame, false) }
    }
}
