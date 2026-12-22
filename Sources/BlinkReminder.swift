import Cocoa

/// 眨眼节律提醒（v2）
///
/// 走周边视觉通道，不弹窗、不出声、不抢焦点：
///   1. 菜单栏眼睛闭合动画（0.8s 镜像眨眼反射）
///   2. 两次之间最后 30% 渐暗，图标本身就是干眼进度条
///   3. 可选屏幕边缘极淡呼吸光晕（v2 跟随当前护眼主题色，深夜自动切琥珀暖光）
final class BlinkReminder {

    // MARK: - 外部依赖

    var buttonProvider: (() -> NSStatusBarButton?)?
    var didFinishBlink: (() -> Void)?

    // MARK: - 状态

    private(set) var isAnimating = false
    private var secondsSinceBlink: TimeInterval = 0
    private var lastDimUpdate: TimeInterval = 0
    private var animTimer: Timer?
    private var haloWindows: [NSWindow] = []
    private var haloStart: CFTimeInterval = 0
    private var haloDisplayTimer: Timer?

    private let frameInterval: TimeInterval = 0.04
    private let totalFrames = 20

    // MARK: - 配置（统一读写 AppDefaults.store）

    var isEnabled: Bool {
        get {
            if AppDefaults.store.object(forKey: ConfigKeys.blinkReminderEnabled) == nil { return true }
            return AppDefaults.store.bool(forKey: ConfigKeys.blinkReminderEnabled)
        }
        set {
            AppDefaults.store.set(newValue, forKey: ConfigKeys.blinkReminderEnabled)
            if !newValue { reset(restoreIcon: true) }
        }
    }

    var intervalMinutes: Int {
        get {
            let v = AppDefaults.store.integer(forKey: ConfigKeys.blinkIntervalMinutes)
            return v > 0 ? v : 5
        }
        set {
            AppDefaults.store.set(newValue, forKey: ConfigKeys.blinkIntervalMinutes)
            reset(restoreIcon: true)
        }
    }

    var haloEnabled: Bool {
        get { AppDefaults.store.bool(forKey: ConfigKeys.blinkHaloEnabled) }
        set { AppDefaults.store.set(newValue, forKey: ConfigKeys.blinkHaloEnabled) }
    }

    var intervalSeconds: TimeInterval { TimeInterval(intervalMinutes * 60) }

    var secondsUntilNext: TimeInterval {
        max(0, intervalSeconds - secondsSinceBlink)
    }

    var progress: Double {
        guard intervalSeconds > 0 else { return 0 }
        return min(1.0, max(0.0, secondsSinceBlink / intervalSeconds))
    }

    // MARK: - 主循环

    func tick(active: Bool) {
        guard isEnabled, active, !isAnimating else { return }

        secondsSinceBlink += 1

        if secondsSinceBlink >= intervalSeconds {
            fire(manual: false)
            return
        }

        if secondsSinceBlink - lastDimUpdate >= 3 {
            lastDimUpdate = secondsSinceBlink
            updateDimming()
        }
    }

    private func updateDimming() {
        guard let button = buttonProvider?(), !isAnimating else { return }
        let p = min(1, secondsSinceBlink / intervalSeconds)
        let dimStart = 0.70
        let alpha: CGFloat
        if p <= dimStart {
            alpha = 1.0
        } else {
            let t = (p - dimStart) / (1 - dimStart)
            alpha = 1.0 - 0.4 * t
        }
        button.alphaValue = alpha
    }

    // MARK: - 触发

    func fire(manual: Bool = false) {
        guard !isAnimating else { return }
        secondsSinceBlink = 0
        lastDimUpdate = 0
        if !manual {
            Stats.shared.recordBlinkReminder()
        }
        animateBlink()
        if haloEnabled { playHalo() }
        logDebug("眨眼节律：\(manual ? "手动演示" : "到点提醒")，间隔 \(intervalMinutes) 分钟")
    }

    // MARK: - 菜单栏眨眼动画

    private func animateBlink() {
        guard let button = buttonProvider?() else { return }
        isAnimating = true
        button.alphaValue = 1.0

        let open = symbol("eye.fill")
        let closed = symbol("eye.half.closed.fill")
        var frame = 0

        animTimer?.invalidate()
        animTimer = Timer.scheduledTimer(withTimeInterval: frameInterval, repeats: true) { [weak self] t in
            guard let self = self, let button = self.buttonProvider?() else {
                t.invalidate()
                return
            }
            frame += 1

            switch frame {
            case 0...5:
                button.image = open
                button.alphaValue = 1.0
            case 6...8:
                button.image = closed
                button.alphaValue = 0.55
            case 9...11:
                button.image = closed
                button.alphaValue = 0.30
            case 12...15:
                button.image = open
                button.alphaValue = 0.85
            default:
                button.image = open
                button.alphaValue = 1.0
            }

            if frame >= self.totalFrames {
                t.invalidate()
                self.animTimer = nil
                self.isAnimating = false
                button.alphaValue = 1.0
                self.didFinishBlink?()
            }
        }
        if let timer = animTimer {
            RunLoop.main.add(timer, forMode: .common)
        }
    }

    private func symbol(_ name: String) -> NSImage? {
        let cfg = NSImage.SymbolConfiguration(pointSize: 16, weight: .medium)
        guard let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(cfg) else { return nil }
        img.isTemplate = true
        return img
    }

    func previewHalo() {
        playHalo()
    }

    // MARK: - 边缘光晕（主题自适应）

    private func playHalo() {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return }

        let accentColor = Style.activeTheme.accent.nsColor

        haloWindows.forEach { $0.orderOut(nil) }
        haloWindows.removeAll()

        for screen in screens {
            let w = NSWindow(contentRect: screen.frame,
                             styleMask: .borderless,
                             backing: .buffered,
                             defer: false)
            w.isOpaque = false
            w.backgroundColor = .clear
            w.hasShadow = false
            w.ignoresMouseEvents = true
            w.level = .screenSaver
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            let v = BlinkHaloView(frame: NSRect(origin: .zero, size: screen.frame.size), accentColor: accentColor)
            w.contentView = v
            w.setFrame(screen.frame, display: true)
            w.orderFront(nil)
            haloWindows.append(w)
        }

        haloStart = CACurrentMediaTime()
        haloDisplayTimer?.invalidate()
        haloDisplayTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] t in
            guard let self = self else { t.invalidate(); return }
            let elapsed = CACurrentMediaTime() - self.haloStart
            let duration = 3.0
            if elapsed >= duration {
                t.invalidate()
                self.haloDisplayTimer = nil
                self.haloWindows.forEach { $0.orderOut(nil) }
                self.haloWindows.removeAll()
                return
            }
            let peak: CGFloat = 0.08
            let v: CGFloat
            if elapsed < 1.2 {
                v = peak * CGFloat(elapsed / 1.2)
            } else if elapsed < 1.8 {
                v = peak
            } else {
                v = peak * CGFloat(1 - (elapsed - 1.8) / 1.2)
            }
            self.haloWindows.compactMap { $0.contentView as? BlinkHaloView }
                .forEach { $0.intensity = v }
        }
        if let t = haloDisplayTimer {
            RunLoop.main.add(t, forMode: .common)
        }
    }

    // MARK: - 重置

    func reset(restoreIcon: Bool) {
        secondsSinceBlink = 0
        lastDimUpdate = 0
        animTimer?.invalidate()
        animTimer = nil
        isAnimating = false
        haloDisplayTimer?.invalidate()
        haloDisplayTimer = nil
        haloWindows.forEach { $0.orderOut(nil) }
        haloWindows.removeAll()
        if restoreIcon {
            buttonProvider?()?.alphaValue = 1.0
            didFinishBlink?()
        }
    }
}

// MARK: - 光晕视图

final class BlinkHaloView: NSView {

    private let accentColor: NSColor
    private let band: CGFloat = 110

    var intensity: CGFloat = 0 {
        didSet { if abs(oldValue - intensity) > 0.0005 { needsDisplay = true } }
    }

    init(frame: NSRect, accentColor: NSColor) {
        self.accentColor = accentColor
        super.init(frame: frame)
    }

    required init?(coder: NSCoder) {
        self.accentColor = Style.activeTheme.accent.nsColor
        super.init(coder: coder)
    }

    override var isOpaque: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        guard intensity > 0.0005 else { return }
        let b = bounds
        let top = NSRect(x: 0, y: b.height - band, width: b.width, height: band)
        let bottom = NSRect(x: 0, y: 0, width: b.width, height: band)
        let left = NSRect(x: 0, y: 0, width: band, height: b.height)
        let right = NSRect(x: b.width - band, y: 0, width: band, height: b.height)

        let edge = accentColor.withAlphaComponent(intensity)
        let clear = accentColor.withAlphaComponent(0)

        NSGradient(starting: edge, ending: clear)?.draw(in: top, angle: -90)
        NSGradient(starting: edge, ending: clear)?.draw(in: bottom, angle: 90)
        NSGradient(starting: edge, ending: clear)?.draw(in: left, angle: 0)
        NSGradient(starting: edge, ending: clear)?.draw(in: right, angle: 180)
    }
}
