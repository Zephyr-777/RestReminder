import Cocoa
import CoreGraphics

/// 微休息全屏指引（Micro-break Overlay v2）
///
/// 专为 20-20-20 与眼科「泪膜重涂」临床动作设计的 10~20 秒微休息引导。
///
/// v2 升级：
///   1. 主题自适应（支持极光青 / 林间苔绿 / 琥珀暖夜 / 暮色星蓝，22:00 后自动低蓝光暖夜）。
///   2. 防误触宽限期（默认前 2 秒）：打字瞬间不会因惯性敲键意外秒杀微休息，
///      Esc 键或显式点击底部「推迟 2 分钟」「提前跳过」胶囊按钮可从容退出。
///   3. 4 步进度指示点 + 连续完成连击提示 + 双屏统一协调渲染（主屏交互、副屏安静陪衬）。
final class MicroBreakOverlay {

    private var windows: [NSWindow] = []
    private var keyMonitor: Any?
    private var timer: Timer?
    private var finished = false
    private let duration: TimeInterval
    private let graceSeconds: TimeInterval
    private let theme: RestTheme
    private let completedCountToday: Int
    private let streakCount: Int

    private var presentedAt: Date = Date()
    private var deadline: Date?

    // 动态可切换图层
    private var iconLayer: CALayer?
    private var iconWrapLayer: CALayer?
    private var stepTagLayer: CATextLayer?
    private var titleLayer: CATextLayer?
    private var subtitleLayer: CATextLayer?
    private var countdownLayer: CATextLayer?
    private var hintLayer: CATextLayer?
    private var stepDotLayers: [CALayer] = []
    private var currentPhase: Int = -1

    /// 结束回调：(naturallyCompleted, snoozedMinutes)
    var onFinish: ((Bool, Int?) -> Void)?

    init(
        duration: TimeInterval = 15.0,
        graceSeconds: TimeInterval = 2.0,
        theme: RestTheme = Style.activeTheme,
        completedCountToday: Int = 0,
        streakCount: Int = 0
    ) {
        self.duration = max(5.0, duration)
        self.graceSeconds = max(0.0, graceSeconds)
        self.theme = theme
        self.completedCountToday = completedCountToday
        self.streakCount = streakCount
    }

    var isShowing: Bool { !windows.isEmpty }

    func present() {
        guard windows.isEmpty else { return }
        finished = false
        currentPhase = -1
        presentedAt = Date()
        deadline = presentedAt.addingTimeInterval(duration)

        let screens = NSScreen.screens
        let primaryScreen = preferredPrimaryScreen(in: screens)

        for screen in screens {
            let isPrimary = (screen == primaryScreen)
            let win = OverlayWindow(contentRect: screen.frame,
                                    styleMask: [.borderless],
                                    backing: .buffered,
                                    defer: false,
                                    screen: screen)
            win.level = NSWindow.Level(rawValue: 1400)
            win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            win.isOpaque = false
            win.backgroundColor = .clear
            win.hasShadow = false
            win.isMovable = false
            win.animationBehavior = .none
            win.contentView?.wantsLayer = true

            if let content = win.contentView {
                buildLayers(in: content, isPrimary: isPrimary)
                if isPrimary {
                    addControlButtons(to: content)
                }
            }
            win.orderFrontRegardless()
            windows.append(win)
        }

        NSApp.activate(ignoringOtherApps: true)
        if let primaryWin = windows.first(where: { $0.screen == primaryScreen }) ?? windows.first {
            primaryWin.makeKey()
        }

        // 键盘监听：
        //   · Esc：始终可退出（哪怕在宽限期内，按 Esc 明确表达用户意图）
        //   · S 键（宽限期后）：推迟 2 分钟
        //   · 其它按键在宽限期内被温柔拦截，避免打字惯性误杀微休息
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self = self else { return event }
            let elapsed = Date().timeIntervalSince(self.presentedAt)

            if event.keyCode == 53 { // Esc
                self.dismiss(animated: true, naturally: false, snoozedMinutes: nil)
                return nil
            }

            if elapsed < self.graceSeconds {
                self.flashGraceHint()
                return nil
            }

            if event.charactersIgnoringModifiers?.lowercased() == "s" {
                self.dismiss(animated: true, naturally: false, snoozedMinutes: 2)
                return nil
            }

            // 空格 / 回车也可以在宽限期后跳过
            if event.keyCode == 49 || event.keyCode == 36 {
                self.dismiss(animated: true, naturally: false, snoozedMinutes: nil)
                return nil
            }

            return nil
        }

        timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(timer!, forMode: .common)
        tick()
    }

    func dismiss(animated: Bool = true, naturally: Bool = false, snoozedMinutes: Int? = nil) {
        guard !finished else { return }
        finished = true

        removeMonitors()
        timer?.invalidate()
        timer = nil

        let wins = windows
        windows.removeAll()

        let cb = onFinish
        onFinish = nil

        guard animated else {
            wins.forEach { $0.orderOut(nil) }
            cb?(naturally, snoozedMinutes)
            return
        }

        let curve = CAMediaTimingFunction(controlPoints: 0.4, 0.0, 0.2, 1.0)
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.55)
        CATransaction.setAnimationTimingFunction(curve)
        for win in wins {
            for layer in win.contentView?.layer?.sublayers ?? [] {
                layer.transform = CATransform3DMakeScale(1.035, 1.035, 1.0)
            }
        }
        CATransaction.commit()

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.55
            ctx.timingFunction = curve
            wins.forEach { $0.animator().alphaValue = 0 }
        } completionHandler: {
            wins.forEach { $0.orderOut(nil) }
            cb?(naturally, snoozedMinutes)
        }
    }

    private func preferredPrimaryScreen(in screens: [NSScreen]) -> NSScreen? {
        let mouseLoc = NSEvent.mouseLocation
        return screens.first { NSMouseInRect(mouseLoc, $0.frame, false) } ?? NSScreen.main ?? screens.first
    }

    private func removeMonitors() {
        if let km = keyMonitor { NSEvent.removeMonitor(km) }
        keyMonitor = nil
    }

    private func flashGraceHint() {
        guard let layer = hintLayer else { return }
        crossFadeText(
            layer: layer,
            text: "防误触保护中 · 按 Esc 或点击下方按钮可随时跳过",
            font: NSFont.systemFont(ofSize: 12.5, weight: .medium),
            color: theme.accent.nsColor(alpha: 0.85),
            kern: 1.5
        )
    }

    // MARK: - 交互按钮（推迟 2 分 / 提前跳过）

    private func addControlButtons(to content: NSView) {
        let w = content.bounds.width
        let h = content.bounds.height

        let barW: CGFloat = 292
        let barH: CGFloat = 36
        let container = NSView(frame: NSRect(
            x: (w - barW) / 2,
            y: h * 0.105,
            width: barW,
            height: barH
        ))
        container.wantsLayer = true
        container.alphaValue = 0

        let snoozeBtn = makeOverlayPillButton(
            title: "推迟 2 分钟 (S)",
            frame: NSRect(x: 0, y: 0, width: 142, height: barH),
            accentTint: false,
            action: #selector(snoozeButtonClicked)
        )
        let skipBtn = makeOverlayPillButton(
            title: "提前跳过 (Esc)",
            frame: NSRect(x: 152, y: 0, width: 140, height: barH),
            accentTint: false,
            action: #selector(skipButtonClicked)
        )
        container.addSubview(snoozeBtn)
        container.addSubview(skipBtn)
        content.addSubview(container)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.85) { [weak container] in
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.65
                container?.animator().alphaValue = 1.0
            }
        }
    }

    private func makeOverlayPillButton(title: String, frame: NSRect, accentTint: Bool, action: Selector) -> NSButton {
        let btn = NSButton(frame: frame)
        btn.title = title
        btn.isBordered = false
        btn.wantsLayer = true
        btn.target = self
        btn.action = action
        btn.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
        btn.contentTintColor = NSColor(white: 1.0, alpha: 0.86)
        btn.attributedTitle = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: 12.5, weight: .medium),
            .foregroundColor: accentTint ? theme.accent.nsColor(alpha: 0.95) : NSColor(white: 1.0, alpha: 0.82),
            .kern: 0.8
        ])
        btn.layer?.cornerRadius = frame.height / 2
        btn.layer?.backgroundColor = NSColor(white: 1.0, alpha: accentTint ? 0.14 : 0.08).cgColor
        btn.layer?.borderWidth = 1.0
        btn.layer?.borderColor = (accentTint ? theme.accent.nsColor(alpha: 0.45) : NSColor(white: 1.0, alpha: 0.14)).cgColor
        return btn
    }

    @objc private func snoozeButtonClicked() {
        dismiss(animated: true, naturally: false, snoozedMinutes: 2)
    }

    @objc private func skipButtonClicked() {
        dismiss(animated: true, naturally: false, snoozedMinutes: nil)
    }

    // MARK: - 步骤流转

    private func tick() {
        guard let deadline = deadline else { return }
        let now = Date()
        let elapsed = max(0, duration - deadline.timeIntervalSince(now))
        let remaining = max(0, Int(ceil(deadline.timeIntervalSince(now))))

        if remaining <= 0 {
            timer?.invalidate()
            timer = nil
            updateCountdown(text: "0s")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                self?.dismiss(animated: true, naturally: true, snoozedMinutes: nil)
            }
            return
        }

        updateCountdown(text: "\(remaining)s")

        let blinkPhaseStart = max(8.0, duration - 4.0)
        let targetPhase: Int
        if elapsed < 2.5 {
            targetPhase = 1
        } else if elapsed < 6.0 {
            targetPhase = 2
        } else if elapsed < blinkPhaseStart {
            targetPhase = 3
        } else {
            targetPhase = 4
        }

        if targetPhase != currentPhase {
            currentPhase = targetPhase
            applyPhase(phase: targetPhase)
        }
    }

    private func applyPhase(phase: Int) {
        let symbolName: String
        let stepText: String
        let titleText: String
        let subText: String

        switch phase {
        case 1:
            symbolName = "eye.slash.fill"
            stepText = "步骤 1/4 · 睑板腺泵压"
            titleText = "闭紧双眼 2 秒"
            subText = "上下睑缘完全贴合 · 挤压睑板腺分泌脂质"
        case 2:
            symbolName = "eye.fill"
            stepText = "步骤 2/4 · 泪膜重涂"
            titleText = "自然睁开 · 缓慢眨眼"
            subText = "脂质层均匀铺展 · 完成泪膜重涂锁水"
        case 3:
            symbolName = "binoculars.fill"
            stepText = "步骤 3/4 · 睫状肌放松"
            titleText = "看向 6 米以外"
            subText = "这几秒不要看手机 · 让睫状肌彻底松开"
        default:
            symbolName = "eye.fill"
            stepText = "步骤 4/4 · 眨眼保护"
            titleText = "记得多眨眼"
            subText = "回到屏幕后最容易忘的就是眨眼 · 每眨一次都在重铺泪膜"
        }

        // 更新 4 步进度指示点
        for (idx, dot) in stepDotLayers.enumerated() {
            let stepIdx = idx + 1
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.3)
            if stepIdx == phase {
                dot.backgroundColor = theme.accent.nsColor(alpha: 1.0).cgColor
                dot.transform = CATransform3DMakeScale(1.45, 1.45, 1.0)
            } else if stepIdx < phase {
                dot.backgroundColor = theme.accent.nsColor(alpha: 0.48).cgColor
                dot.transform = CATransform3DIdentity
            } else {
                dot.backgroundColor = NSColor(white: 1.0, alpha: 0.18).cgColor
                dot.transform = CATransform3DIdentity
            }
            CATransaction.commit()
        }

        // 图标切换：spring 弹跳 + 交叉淡入
        if let iconLayer = iconLayer, let wrap = iconWrapLayer {
            let scale = windows.first?.backingScaleFactor ?? 2.0
            if let img = renderSymbolImage(name: symbolName, pointSize: 84) {
                var proposed = CGRect(origin: .zero, size: img.size)
                if let cg = img.cgImage(forProposedRect: &proposed, context: nil, hints: nil) {
                    let pop = CASpringAnimation(keyPath: "transform.scale")
                    pop.fromValue = 0.75
                    pop.toValue = 1.0
                    pop.mass = 0.8
                    pop.stiffness = 200
                    pop.damping = 12
                    pop.duration = pop.settlingDuration
                    wrap.add(pop, forKey: "mb.iconPop")

                    let crossFade = CABasicAnimation(keyPath: "opacity")
                    crossFade.fromValue = 0.0
                    crossFade.toValue = 1.0
                    crossFade.duration = 0.3
                    crossFade.timingFunction = CAMediaTimingFunction(name: .easeIn)
                    iconLayer.add(crossFade, forKey: "mb.iconCrossFade")

                    iconLayer.contents = cg
                    iconLayer.contentsScale = scale
                }
            }
        }

        if phase == 4, let iconLayer = iconLayer {
            addBlinkAnimation(to: iconLayer)
        }

        crossFadeText(layer: stepTagLayer, text: stepText,
                      font: NSFont.systemFont(ofSize: 14, weight: .semibold),
                      color: theme.accent.nsColor(alpha: 0.95),
                      kern: 2.5)
        crossFadeText(layer: titleLayer, text: titleText,
                      font: NSFont.systemFont(ofSize: 52, weight: .bold),
                      color: theme.titleColor.nsColor,
                      kern: 3.0)
        crossFadeText(layer: subtitleLayer, text: subText,
                      font: NSFont.systemFont(ofSize: 21, weight: .regular),
                      color: theme.subtitleColor.nsColor,
                      kern: 1.5)
    }

    private func crossFadeText(layer: CATextLayer?, text: String, font: NSFont, color: NSColor, kern: CGFloat) {
        guard let layer = layer else { return }

        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.0
        fade.toValue = 1.0
        fade.duration = 0.35
        fade.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 0.61, 0.36, 1.0)
        layer.add(fade, forKey: "mb.textFade")

        let rise = CABasicAnimation(keyPath: "transform.translation.y")
        rise.fromValue = -8.0
        rise.toValue = 0.0
        rise.duration = 0.35
        rise.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 0.61, 0.36, 1.0)
        layer.add(rise, forKey: "mb.textRise")

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.string = NSAttributedString(string: text, attributes: [
            .font: font,
            .foregroundColor: color,
            .kern: kern
        ])
        CATransaction.commit()
    }

    private func updateCountdown(text: String) {
        guard let layer = countdownLayer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.string = NSAttributedString(string: text, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 15, weight: .medium),
            .foregroundColor: NSColor(white: 1.0, alpha: 0.64),
            .kern: 1.0
        ])
        CATransaction.commit()
    }

    private func fadeIn(_ layer: CALayer, delay: TimeInterval, duration: TimeInterval, rise: CGFloat) {
        let begin = CACurrentMediaTime() + delay
        let curve = CAMediaTimingFunction(controlPoints: 0.22, 0.61, 0.36, 1.0)

        let opacity = CABasicAnimation(keyPath: "opacity")
        opacity.fromValue = 0
        opacity.toValue = 1
        opacity.duration = duration
        opacity.beginTime = begin
        opacity.fillMode = .backwards
        opacity.isRemovedOnCompletion = false
        opacity.timingFunction = curve
        layer.add(opacity, forKey: "mb.fadeIn")
        layer.opacity = 1

        if rise != 0 {
            let move = CABasicAnimation(keyPath: "transform.translation.y")
            move.fromValue = -rise
            move.toValue = 0
            move.duration = duration
            move.beginTime = begin
            move.fillMode = .backwards
            move.isRemovedOnCompletion = false
            move.timingFunction = curve
            layer.add(move, forKey: "mb.riseIn")
        }
    }

    // MARK: - Layer 构建

    private func buildLayers(in view: NSView, isPrimary: Bool) {
        guard let root = view.layer else { return }
        let w = view.bounds.width
        let h = view.bounds.height
        let scale = view.window?.backingScaleFactor ?? 2.0

        func fromTop(_ offset: CGFloat) -> CGFloat { h - offset }

        // 背景：匹配当前主题（含深夜低蓝光琥珀）
        let bg = CAGradientLayer()
        bg.type = .radial
        bg.frame = CGRect(x: 0, y: 0, width: w, height: h)
        bg.colors = [
            theme.bgInner.nsColor(alpha: 0.96).cgColor,
            theme.bgOuter.nsColor(alpha: 0.98).cgColor
        ]
        bg.locations = [0, 1]
        bg.startPoint = CGPoint(x: 0.5, y: Style.Background.centerY)
        bg.endPoint = CGPoint(x: 1.15, y: 1.3)
        root.addSublayer(bg)
        fadeIn(bg, delay: 0, duration: 0.45, rise: 0)

        // 副屏保持干净宁静，只放微弱光晕与一句轻提示
        if !isPrimary {
            let subHint = makeTextLayer(
                text: "微休息中 · 让眼睛放松片刻",
                font: NSFont.systemFont(ofSize: 18, weight: .light),
                color: theme.subtitleColor.nsColor(alpha: 0.45),
                kern: 3.0,
                width: w,
                center: CGPoint(x: w / 2, y: h / 2),
                lineHeight: 30,
                scale: scale
            )
            root.addSublayer(subHint)
            fadeIn(subHint, delay: 0.2, duration: 0.8, rise: 0)
            return
        }

        let glowCenter = CGPoint(x: w / 2, y: fromTop(h * 0.365))
        let stepCenter = CGPoint(x: w / 2, y: fromTop(h * 0.495))
        let titleCenter = CGPoint(x: w / 2, y: fromTop(h * 0.56))
        let subtitleCenter = CGPoint(x: w / 2, y: fromTop(h * 0.63))
        let dotsCenterY = fromTop(h * 0.69)
        let cdCenter = CGPoint(x: w / 2, y: fromTop(h * 0.725))
        let barCenter = CGPoint(x: w / 2, y: fromTop(h * 0.76))
        let hintCenter = CGPoint(x: w / 2, y: fromTop(h * 0.935))

        // 顶部模式徽标 + 连击提示
        var badgeText = Style.isNightCareActiveNow
            ? "🌙 深夜护眼 · 微休息泪膜重涂操"
            : "🌱 微休息 · 泪膜重涂操"
        if streakCount >= 2 {
            badgeText += "  ·  今日已连续完成 \(streakCount) 次"
        } else if completedCountToday > 0 {
            badgeText += "  ·  今日第 \(completedCountToday + 1) 次"
        }

        let topBadge = makeTextLayer(
            text: badgeText,
            font: NSFont.systemFont(ofSize: 14, weight: .medium),
            color: theme.accent.nsColor(alpha: 0.78),
            kern: 2.5,
            width: w,
            center: CGPoint(x: w / 2, y: fromTop(h * 0.165)),
            lineHeight: 24,
            scale: scale
        )
        root.addSublayer(topBadge)
        fadeIn(topBadge, delay: 0.15, duration: 0.8, rise: 10)

        // 外层缓慢旋转薄环
        let ringSize: CGFloat = 310
        let ring = CAShapeLayer()
        let ringPath = CGMutablePath()
        ringPath.addEllipse(in: CGRect(x: -ringSize / 2, y: -ringSize / 2, width: ringSize, height: ringSize))
        ring.path = ringPath
        ring.fillColor = nil
        ring.strokeColor = theme.accent.nsColor(alpha: 0.10).cgColor
        ring.lineWidth = 1.0
        ring.lineDashPattern = [4, 8]
        ring.position = glowCenter
        root.addSublayer(ring)
        fadeIn(ring, delay: 0.2, duration: 1.0, rise: 0)

        let ringRotate = CABasicAnimation(keyPath: "transform.rotation.z")
        ringRotate.fromValue = 0
        ringRotate.toValue = CGFloat.pi * 2
        ringRotate.duration = 40.0
        ringRotate.repeatCount = .infinity
        ring.add(ringRotate, forKey: "mb.ringRotate")

        // 中央呼吸光晕
        let glowWrap = CALayer()
        let glowSize: CGFloat = 680
        glowWrap.bounds = CGRect(x: 0, y: 0, width: glowSize, height: glowSize)
        glowWrap.position = glowCenter
        root.addSublayer(glowWrap)
        fadeIn(glowWrap, delay: 0.08, duration: 1.0, rise: 0)

        let glow = CAGradientLayer()
        glow.type = .radial
        glow.frame = glowWrap.bounds
        glow.colors = [
            theme.accent.nsColor(alpha: 0.28).cgColor,
            theme.accent.nsColor(alpha: 0.0).cgColor
        ]
        glow.locations = [0, 1]
        glow.startPoint = CGPoint(x: 0.5, y: 0.5)
        glow.endPoint = CGPoint(x: 1, y: 1)
        glowWrap.addSublayer(glow)

        let glowBreatheOp = CABasicAnimation(keyPath: "opacity")
        glowBreatheOp.fromValue = 0.5
        glowBreatheOp.toValue = 1.0
        glowBreatheOp.duration = 2.6
        glowBreatheOp.autoreverses = true
        glowBreatheOp.repeatCount = .infinity
        glowBreatheOp.beginTime = CACurrentMediaTime() + 1.0
        glowBreatheOp.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        glow.add(glowBreatheOp, forKey: "mb.glowBreatheOp")
        glow.opacity = 1

        let glowBreatheScale = CABasicAnimation(keyPath: "transform.scale")
        glowBreatheScale.fromValue = 0.93
        glowBreatheScale.toValue = 1.07
        glowBreatheScale.duration = 2.6
        glowBreatheScale.autoreverses = true
        glowBreatheScale.repeatCount = .infinity
        glowBreatheScale.beginTime = CACurrentMediaTime() + 1.0
        glowBreatheScale.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        glow.add(glowBreatheScale, forKey: "mb.glowBreatheScale")

        // 图标容器
        let iconWrap = CALayer()
        let iconWrapSize: CGFloat = 160
        iconWrap.bounds = CGRect(x: 0, y: 0, width: iconWrapSize, height: iconWrapSize)
        iconWrap.position = glowCenter
        root.addSublayer(iconWrap)
        iconWrapLayer = iconWrap

        let icon = CALayer()
        let iconSize: CGFloat = 130
        icon.bounds = CGRect(x: 0, y: 0, width: iconSize, height: iconSize)
        icon.position = CGPoint(x: iconWrapSize / 2, y: iconWrapSize / 2)
        icon.contentsGravity = .resizeAspect
        iconWrap.addSublayer(icon)
        iconLayer = icon

        fadeIn(iconWrap, delay: 0.18, duration: 0.5, rise: 0)

        let pop = CASpringAnimation(keyPath: "transform.scale")
        pop.fromValue = 0.6
        pop.toValue = 1.0
        pop.mass = 1.0
        pop.stiffness = 180
        pop.damping = 13
        pop.duration = pop.settlingDuration
        pop.beginTime = CACurrentMediaTime() + 0.18
        pop.fillMode = .backwards
        pop.isRemovedOnCompletion = false
        iconWrap.add(pop, forKey: "mb.popIn")
        iconWrap.transform = CATransform3DIdentity

        let iconBreathe = CABasicAnimation(keyPath: "transform.scale")
        iconBreathe.fromValue = 1.0
        iconBreathe.toValue = 1.06
        iconBreathe.duration = 2.6
        iconBreathe.autoreverses = true
        iconBreathe.repeatCount = .infinity
        iconBreathe.beginTime = CACurrentMediaTime() + 1.0
        iconBreathe.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        icon.add(iconBreathe, forKey: "mb.iconBreathe")

        // 步骤标签 / 主标题 / 副标题
        let stepLayer = makeTextLayer(
            text: "",
            font: NSFont.systemFont(ofSize: 14, weight: .semibold),
            color: theme.accent.nsColor(alpha: 0.9),
            kern: 2.5,
            width: w,
            center: stepCenter,
            lineHeight: 22,
            scale: scale
        )
        root.addSublayer(stepLayer)
        fadeIn(stepLayer, delay: 0.35, duration: 0.6, rise: 14)
        stepTagLayer = stepLayer

        let tLayer = makeTextLayer(
            text: "",
            font: NSFont.systemFont(ofSize: 52, weight: .bold),
            color: theme.titleColor.nsColor,
            kern: 3.0,
            width: w,
            center: titleCenter,
            lineHeight: 70,
            scale: scale
        )
        root.addSublayer(tLayer)
        fadeIn(tLayer, delay: 0.42, duration: 0.7, rise: 20)
        titleLayer = tLayer

        let sLayer = makeTextLayer(
            text: "",
            font: NSFont.systemFont(ofSize: 21, weight: .regular),
            color: theme.subtitleColor.nsColor,
            kern: 1.5,
            width: w,
            center: subtitleCenter,
            lineHeight: 34,
            scale: scale
        )
        root.addSublayer(sLayer)
        fadeIn(sLayer, delay: 0.55, duration: 0.7, rise: 16)
        subtitleLayer = sLayer

        // 4 步进度小圆点
        stepDotLayers = []
        let dotSpacing: CGFloat = 20
        let totalDotsW = dotSpacing * 3
        let startDotX = w / 2 - totalDotsW / 2
        for i in 0..<4 {
            let dot = CALayer()
            dot.bounds = CGRect(x: 0, y: 0, width: 6, height: 6)
            dot.cornerRadius = 3
            dot.position = CGPoint(x: startDotX + CGFloat(i) * dotSpacing, y: dotsCenterY)
            dot.backgroundColor = NSColor(white: 1.0, alpha: 0.18).cgColor
            root.addSublayer(dot)
            fadeIn(dot, delay: 0.6, duration: 0.5, rise: 0)
            stepDotLayers.append(dot)
        }

        // 倒计时数字
        let cdLayer = makeTextLayer(
            text: "\(Int(duration))s",
            font: NSFont.monospacedDigitSystemFont(ofSize: 15, weight: .medium),
            color: NSColor(white: 1.0, alpha: 0.64),
            kern: 1.0,
            width: w,
            center: cdCenter,
            lineHeight: 24,
            scale: scale
        )
        root.addSublayer(cdLayer)
        fadeIn(cdLayer, delay: 0.65, duration: 0.6, rise: 0)
        countdownLayer = cdLayer

        // 进度条 + 发光尾迹
        let barWidth: CGFloat = 360
        let barHeight: CGFloat = 4
        let barStart: TimeInterval = 0.8
        let barDuration = max(0.6, duration - barStart)

        let track = CALayer()
        track.bounds = CGRect(x: 0, y: 0, width: barWidth, height: barHeight)
        track.position = barCenter
        track.cornerRadius = barHeight / 2
        track.backgroundColor = NSColor(white: 1.0, alpha: 0.10).cgColor
        root.addSublayer(track)
        fadeIn(track, delay: 0.7, duration: 0.6, rise: 0)

        let fill = CALayer()
        fill.bounds = CGRect(x: 0, y: 0, width: barWidth, height: barHeight)
        fill.anchorPoint = CGPoint(x: 0, y: 0.5)
        fill.position = CGPoint(x: barCenter.x - barWidth / 2, y: barCenter.y)
        fill.cornerRadius = barHeight / 2
        fill.backgroundColor = theme.accent.nsColor.cgColor
        fill.opacity = 0
        root.addSublayer(fill)

        let progressAnim = CABasicAnimation(keyPath: "transform.scale.x")
        progressAnim.fromValue = 0.001
        progressAnim.toValue = 1.0
        progressAnim.duration = barDuration
        progressAnim.beginTime = CACurrentMediaTime() + barStart
        progressAnim.fillMode = .backwards
        progressAnim.isRemovedOnCompletion = false
        progressAnim.timingFunction = CAMediaTimingFunction(name: .linear)
        fill.add(progressAnim, forKey: "mb.progress")
        fill.transform = CATransform3DIdentity

        let fillFade = CABasicAnimation(keyPath: "opacity")
        fillFade.fromValue = 0
        fillFade.toValue = 1
        fillFade.duration = 0.5
        fillFade.beginTime = CACurrentMediaTime() + 0.7
        fillFade.fillMode = .backwards
        fillFade.isRemovedOnCompletion = false
        fill.add(fillFade, forKey: "mb.fillFadeIn")
        fill.opacity = 1

        let fillGlow = CALayer()
        fillGlow.bounds = CGRect(x: 0, y: 0, width: barWidth, height: barHeight + 10)
        fillGlow.anchorPoint = CGPoint(x: 0, y: 0.5)
        fillGlow.position = CGPoint(x: barCenter.x - barWidth / 2, y: barCenter.y)
        fillGlow.cornerRadius = (barHeight + 10) / 2
        fillGlow.backgroundColor = theme.accent.nsColor(alpha: 0.24).cgColor
        fillGlow.opacity = 0
        root.insertSublayer(fillGlow, below: fill)

        let glowProgress = CABasicAnimation(keyPath: "transform.scale.x")
        glowProgress.fromValue = 0.001
        glowProgress.toValue = 1.0
        glowProgress.duration = barDuration
        glowProgress.beginTime = CACurrentMediaTime() + barStart
        glowProgress.fillMode = .backwards
        glowProgress.isRemovedOnCompletion = false
        glowProgress.timingFunction = CAMediaTimingFunction(name: .linear)
        fillGlow.add(glowProgress, forKey: "mb.glowProgress")
        fillGlow.transform = CATransform3DIdentity

        let glowPulse = CABasicAnimation(keyPath: "opacity")
        glowPulse.fromValue = 0.14
        glowPulse.toValue = 0.34
        glowPulse.duration = 1.3
        glowPulse.autoreverses = true
        glowPulse.repeatCount = .infinity
        glowPulse.beginTime = CACurrentMediaTime() + barStart + 0.5
        glowPulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        fillGlow.add(glowPulse, forKey: "mb.glowPulse")
        fillGlow.opacity = 0.25

        // 底部说明（准确无误导）
        let hint = makeTextLayer(
            text: "倒计时结束自动收起 · 按 Esc 跳过 · 按 S 推迟 2 分钟",
            font: NSFont.systemFont(ofSize: 12, weight: .regular),
            color: NSColor(white: 1.0, alpha: 0.30),
            kern: 1.8,
            width: w,
            center: hintCenter,
            lineHeight: 20,
            scale: scale
        )
        root.addSublayer(hint)
        fadeIn(hint, delay: 0.9, duration: 0.8, rise: 0)
        hintLayer = hint
    }

    // MARK: - 辅助

    private func makeTextLayer(text: String,
                               font: NSFont,
                               color: NSColor,
                               kern: CGFloat,
                               width: CGFloat,
                               center: CGPoint,
                               lineHeight: CGFloat,
                               scale: CGFloat) -> CATextLayer {
        let layer = CATextLayer()
        layer.contentsScale = scale
        layer.alignmentMode = .center
        layer.truncationMode = .none
        layer.isWrapped = false
        layer.bounds = CGRect(x: 0, y: 0, width: width, height: lineHeight)
        layer.position = center
        layer.string = NSAttributedString(string: text, attributes: [
            .font: font,
            .foregroundColor: color,
            .kern: kern
        ])
        layer.opacity = 0
        return layer
    }

    private func addBlinkAnimation(to layer: CALayer) {
        guard let open = cgImage(symbol: "eye.fill"),
              let closed = cgImage(symbol: "eye.half.closed.fill") else { return }

        let anim = CAKeyframeAnimation(keyPath: "contents")
        anim.values = [open, closed, open, closed, open] as [Any]
        anim.keyTimes = [0.0, 0.2, 0.45, 0.7, 1.0]
        anim.duration = 0.9
        let window = duration - max(8.0, duration - 4.0)
        anim.repeatCount = Float(max(1, Int(window / 0.9)))
        anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(anim, forKey: "mb.iconBlink")
    }

    private func cgImage(symbol: String, pointSize: CGFloat = 84) -> CGImage? {
        guard let img = renderSymbolImage(name: symbol, pointSize: pointSize) else { return nil }
        var proposed = CGRect(origin: .zero, size: img.size)
        return img.cgImage(forProposedRect: &proposed, context: nil, hints: nil)
    }

    private func renderSymbolImage(name: String, pointSize: CGFloat) -> NSImage? {
        let cfg = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .medium)
            .applying(NSImage.SymbolConfiguration(paletteColors: [theme.titleColor.nsColor]))
        return NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(cfg)
    }
}
