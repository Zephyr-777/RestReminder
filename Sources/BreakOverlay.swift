import Cocoa
import AVFoundation

/// 大休息全屏引导 + 4K 原生实时呼吸引擎 / 循环休息画面（v2）
///
/// v2 关键修复与升级：
///   1. 修复多屏 Bug：原版 `bgLayer` 在多屏循环中被副屏覆盖，导致主屏淡出异常。
///      现在主屏引用独立保存（`primaryWindow` + `primaryBgLayer`），副屏保持宁静深色陪衬。
///   2. 接入 4K 实时 GPU 呼吸引擎（`BreathMetalView`），同步显示吸/屏/呼引导词与节律，
///      并支持无缝回退到 `rest-loop.mp4` 经典视频。
///   3. 修复 `dismissFadeSeconds` 配置项未生效问题。
///   4. 动态提示语 + 底部交互胶囊按钮（推迟 5 分钟 / 结束休息）+ 可选护眼体态贴士。
final class BreakOverlay {

    private var windows: [NSWindow] = []
    private var primaryWindow: NSWindow?
    private var primaryBgLayer: CALayer?
    private var leadContentLayers: [CALayer] = []
    private var leadActionContainer: NSView?
    private var loopActionContainer: NSView?

    private var keyMonitor: Any?
    private var finishWork: DispatchWorkItem?
    private var finished = false

    // 4K 实时 Metal 呼吸引擎
    private var metalView: BreathMetalView?
    private var breathPhaseLayer: CATextLayer?
    private var breathPatternTagLayer: CATextLayer?
    private var tipLayer: CATextLayer?

    // 经典循环影片回退播放器
    private var queuePlayer: AVQueuePlayer?
    private var looper: AVPlayerLooper?
    private var videoLayer: AVPlayerLayer?

    /// 是否已进入休息循环画面
    private(set) var isLooping = false
    /// 进入循环的时刻（防止刚进入前 2 秒因鼠标余动误退出）
    private(set) var loopEnteredAt: Date?

    /// 循环中用户要求结束休息的回调
    var onExitLoop: (() -> Void)?
    /// 用户主动选择推迟（分钟）的回调
    var onSnooze: ((Int) -> Void)?

    // 休息倒计时
    private var countdownLayer: CATextLayer?
    private var countdownTimer: Timer?
    private var countdownDeadline: Date?
    private var countdownLastShown: Int = -1
    private var countdownFinished = false

    /// 循环影片文件名
    static let loopVideoName = "rest-loop"

    static var loopVideoURL: URL? {
        if let bundled = Bundle.main.url(forResource: loopVideoName, withExtension: "mp4") {
            return bundled
        }
        let loose = Paths.support + "/" + loopVideoName + ".mp4"
        if FileManager.default.fileExists(atPath: loose) {
            return URL(fileURLWithPath: loose)
        }
        return nil
    }

    static var isLoopVideoAvailable: Bool {
        loopVideoURL != nil
    }

    static var isProceduralAvailable: Bool {
        MTLCreateSystemDefaultDevice() != nil
    }

    /// 是否至少有一种循环休息渲染后端可用（Metal 4K 引擎或 MP4 影片）
    static var isAnyRestVisualAvailable: Bool {
        isProceduralAvailable || isLoopVideoAvailable
    }

    let duration: TimeInterval
    let theme: RestTheme
    let pattern: BreathingPattern
    let willForceSleepOnly: Bool
    let preferProcedural: Bool
    let showWellnessTip: Bool

    /// 结束回调：true = 正常走完引导动画；false = 被用户按 Esc 取消
    var onFinish: ((Bool) -> Void)?

    init(
        duration: TimeInterval,
        theme: RestTheme = Style.activeTheme,
        pattern: BreathingPattern = Style.selectedBreathingPattern,
        willForceSleepOnly: Bool = false,
        preferProcedural: Bool = true,
        showWellnessTip: Bool = true
    ) {
        self.duration = max(3.0, duration)
        self.theme = theme
        self.pattern = pattern
        self.willForceSleepOnly = willForceSleepOnly
        self.preferProcedural = preferProcedural
        self.showWellnessTip = showWellnessTip
    }

    var isShowing: Bool { !windows.isEmpty }

    private var dismissFadeDuration: TimeInterval {
        let configured = AppDefaults.store.double(forKey: ConfigKeys.dismissFadeSeconds)
        return configured > 0.1 ? min(configured, 5.0) : 0.8
    }

    // MARK: - Present / Dismiss

    func present() {
        guard windows.isEmpty else { return }
        finished = false
        removeKeyMonitor()
        leadContentLayers.removeAll()

        let screens = NSScreen.screens
        let primaryScreen = preferredPrimaryScreen(in: screens)

        for screen in screens {
            let isPrimary = (screen == primaryScreen)
            let win = OverlayWindow(contentRect: screen.frame,
                                    styleMask: [.borderless],
                                    backing: .buffered,
                                    defer: false,
                                    screen: screen)
            win.level = NSWindow.Level(rawValue: 1500)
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
                    addLeadActionButtons(to: content)
                }
            }
            win.orderFrontRegardless()
            windows.append(win)
            if isPrimary {
                primaryWindow = win
            }
        }

        NSApp.activate(ignoringOtherApps: true)
        (primaryWindow ?? windows.first)?.makeKey()

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self = self else { return event }
            if event.keyCode == 53 { // Esc
                if self.isLooping {
                    self.onExitLoop?()
                } else {
                    self.finish(naturally: false)
                }
                return nil
            }
            if !self.isLooping && event.charactersIgnoringModifiers?.lowercased() == "s" {
                self.triggerSnooze(minutes: 5)
                return nil
            }
            return event
        }

        let work = DispatchWorkItem { [weak self] in
            self?.finish(naturally: true)
        }
        finishWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }

    func dismiss(animated: Bool = false) {
        removeKeyMonitor()
        finishWork?.cancel()
        finishWork = nil
        isLooping = false
        loopEnteredAt = nil

        let wins = windows
        windows.removeAll()
        primaryWindow = nil
        leadContentLayers.removeAll()

        guard !wins.isEmpty else {
            stopCountdown()
            stopRestVisuals()
            primaryBgLayer = nil
            return
        }

        guard animated else {
            wins.forEach { $0.orderOut(nil) }
            stopCountdown()
            stopRestVisuals()
            primaryBgLayer = nil
            return
        }

        // 保持动画和播放器存活至淡出完成，防止淡出第一帧黑屏跳变
        let player = queuePlayer
        let vLayer = videoLayer
        let mView = metalView
        let cdLayer = countdownLayer
        let phaseLayer = breathPhaseLayer
        let tagLayer = breathPatternTagLayer
        let tLayer = tipLayer

        countdownTimer?.invalidate()
        countdownTimer = nil
        queuePlayer = nil
        looper = nil
        videoLayer = nil
        metalView = nil
        countdownLayer = nil
        breathPhaseLayer = nil
        breathPatternTagLayer = nil
        tipLayer = nil
        primaryBgLayer = nil
        leadActionContainer = nil
        loopActionContainer = nil

        let fadeDur = dismissFadeDuration
        let curve = CAMediaTimingFunction(controlPoints: 0.4, 0.0, 0.2, 1.0)

        CATransaction.begin()
        CATransaction.setAnimationDuration(fadeDur)
        CATransaction.setAnimationTimingFunction(curve)
        for win in wins {
            for layer in win.contentView?.layer?.sublayers ?? [] {
                layer.transform = CATransform3DMakeScale(1.045, 1.045, 1.0)
            }
        }
        CATransaction.commit()

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = fadeDur
            ctx.timingFunction = curve
            wins.forEach { $0.animator().alphaValue = 0 }
        } completionHandler: {
            player?.pause()
            vLayer?.removeFromSuperlayer()
            mView?.stop()
            mView?.removeFromSuperview()
            cdLayer?.removeFromSuperlayer()
            phaseLayer?.removeFromSuperlayer()
            tagLayer?.removeFromSuperlayer()
            tLayer?.removeFromSuperlayer()
            wins.forEach { $0.orderOut(nil) }
        }
    }

    private func preferredPrimaryScreen(in screens: [NSScreen]) -> NSScreen? {
        let mouseLoc = NSEvent.mouseLocation
        return screens.first { NSMouseInRect(mouseLoc, $0.frame, false) } ?? NSScreen.main ?? screens.first
    }

    private func removeKeyMonitor() {
        if let m = keyMonitor { NSEvent.removeMonitor(m) }
        keyMonitor = nil
    }

    private func finish(naturally: Bool) {
        guard !finished else { return }
        finished = true
        let cb = onFinish
        onFinish = nil
        cb?(naturally)
    }

    private func triggerSnooze(minutes: Int) {
        guard !finished else { return }
        finished = true
        finishWork?.cancel()
        finishWork = nil
        onFinish = nil
        let cb = onSnooze
        onSnooze = nil
        dismiss(animated: true)
        cb?(minutes)
    }

    // MARK: - 按钮交互

    private func addLeadActionButtons(to content: NSView) {
        let w = content.bounds.width
        let h = content.bounds.height
        let barW: CGFloat = 296
        let barH: CGFloat = 36
        let container = NSView(frame: NSRect(
            x: (w - barW) / 2,
            y: h * 0.145,
            width: barW,
            height: barH
        ))
        container.wantsLayer = true
        container.alphaValue = 0

        let snoozeBtn = makePillButton(
            title: "推迟 5 分钟 (S)",
            frame: NSRect(x: 0, y: 0, width: 144, height: barH),
            action: #selector(leadSnoozeClicked)
        )
        let cancelBtn = makePillButton(
            title: willForceSleepOnly ? "取消熄屏 (Esc)" : "取消本轮 (Esc)",
            frame: NSRect(x: 152, y: 0, width: 144, height: barH),
            action: #selector(leadCancelClicked)
        )
        container.addSubview(snoozeBtn)
        container.addSubview(cancelBtn)
        content.addSubview(container)
        leadActionContainer = container

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.85) { [weak container] in
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.65
                container?.animator().alphaValue = 1.0
            }
        }
    }

    private func addLoopActionButtons(to content: NSView) {
        let w = content.bounds.width
        let h = content.bounds.height
        let barW: CGFloat = 152
        let barH: CGFloat = 34
        let container = NSView(frame: NSRect(
            x: (w - barW) / 2,
            y: h * 0.055,
            width: barW,
            height: barH
        ))
        container.wantsLayer = true
        container.alphaValue = 0

        let exitBtn = makePillButton(
            title: "结束休息 (Esc)",
            frame: NSRect(x: 0, y: 0, width: barW, height: barH),
            action: #selector(loopExitClicked)
        )
        container.addSubview(exitBtn)
        content.addSubview(container)
        loopActionContainer = container

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak container] in
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.8
                container?.animator().alphaValue = 0.88
            }
        }
    }

    private func makePillButton(title: String, frame: NSRect, action: Selector) -> NSButton {
        let btn = NSButton(frame: frame)
        btn.title = title
        btn.isBordered = false
        btn.wantsLayer = true
        btn.target = self
        btn.action = action
        btn.attributedTitle = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: 12.5, weight: .medium),
            .foregroundColor: NSColor(white: 1.0, alpha: 0.78),
            .kern: 0.8
        ])
        btn.layer?.cornerRadius = frame.height / 2
        btn.layer?.backgroundColor = NSColor(white: 1.0, alpha: 0.08).cgColor
        btn.layer?.borderWidth = 1.0
        btn.layer?.borderColor = NSColor(white: 1.0, alpha: 0.14).cgColor
        return btn
    }

    @objc private func leadSnoozeClicked() {
        triggerSnooze(minutes: 5)
    }

    @objc private func leadCancelClicked() {
        finish(naturally: false)
    }

    @objc private func loopExitClicked() {
        onExitLoop?()
    }

    // MARK: - Lead-in Layer 构建

    private func buildLayers(in view: NSView, isPrimary: Bool) {
        guard let root = view.layer else { return }
        let w = view.bounds.width
        let h = view.bounds.height
        let scale = view.window?.backingScaleFactor ?? 2.0

        func fromTop(_ offset: CGFloat) -> CGFloat { h - offset }

        // 背景：中心微亮的深色径向渐变（按主题动态配色）
        let bg = CAGradientLayer()
        bg.type = .radial
        bg.frame = CGRect(x: 0, y: 0, width: w, height: h)
        bg.colors = [
            theme.bgInner.nsColor.cgColor,
            theme.bgOuter.nsColor.cgColor
        ]
        bg.locations = [0, 1]
        bg.startPoint = CGPoint(x: 0.5, y: Style.Background.centerY)
        bg.endPoint = CGPoint(x: 1.15, y: 1.3)
        root.addSublayer(bg)
        fadeIn(bg, delay: 0, duration: 0.5, rise: 0)

        if !isPrimary {
            // 副屏保持干净的深色护眼陪衬
            let subHint = textLayer(
                text: "大休息中 · 离开屏幕放松身心",
                font: NSFont.systemFont(ofSize: 18, weight: .light),
                color: theme.subtitleColor.nsColor(alpha: 0.42),
                kern: 3,
                width: w,
                center: CGPoint(x: w / 2, y: h / 2),
                lineHeight: 30,
                scale: scale
            )
            root.addSublayer(subHint)
            fadeIn(subHint, delay: 0.25, duration: 0.9, rise: 0)
            return
        }

        // 只记录主屏背景层引用，彻底修复多屏覆盖 Bug
        primaryBgLayer = bg

        let iconCenter = CGPoint(x: w / 2, y: fromTop(h * Style.glowCenterFromTop))
        let titleCenter = CGPoint(x: w / 2, y: fromTop(h * 0.545))
        let subtitleCenter = CGPoint(x: w / 2, y: fromTop(h * 0.625))
        let barCenter = CGPoint(x: w / 2, y: fromTop(h * 0.74))

        // 顶部状态标签
        let topText = Style.isNightCareActiveNow ? "🌙 深夜护眼 · 深度大休息" : "☕️ 深度大休息 · 放松身心"
        let topBadge = textLayer(
            text: topText,
            font: NSFont.systemFont(ofSize: 14, weight: .medium),
            color: theme.accent.nsColor(alpha: 0.78),
            kern: 2.5,
            width: w,
            center: CGPoint(x: w / 2, y: fromTop(h * 0.17)),
            lineHeight: 24,
            scale: scale
        )
        root.addSublayer(topBadge)
        leadContentLayers.append(topBadge)
        fadeIn(topBadge, delay: 0.12, duration: 0.8, rise: 10)

        // 中央光晕
        let glowWrap = CALayer()
        let glowSize: CGFloat = 720
        glowWrap.bounds = CGRect(x: 0, y: 0, width: glowSize, height: glowSize)
        glowWrap.position = iconCenter
        root.addSublayer(glowWrap)
        leadContentLayers.append(glowWrap)
        fadeIn(glowWrap, delay: 0.08, duration: 1.1, rise: 0)

        let glow = CAGradientLayer()
        glow.type = .radial
        glow.frame = glowWrap.bounds
        glow.colors = [
            theme.accent.nsColor(alpha: 0.30).cgColor,
            theme.accent.nsColor(alpha: 0.0).cgColor
        ]
        glow.locations = [0, 1]
        glow.startPoint = CGPoint(x: 0.5, y: 0.5)
        glow.endPoint = CGPoint(x: 1, y: 1)
        glowWrap.addSublayer(glow)

        let glowBreathe = CABasicAnimation(keyPath: "opacity")
        glowBreathe.fromValue = 0.5
        glowBreathe.toValue = 1.0
        glowBreathe.duration = 2.6
        glowBreathe.autoreverses = true
        glowBreathe.repeatCount = .infinity
        glowBreathe.beginTime = CACurrentMediaTime() + 1.2
        glowBreathe.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        glow.add(glowBreathe, forKey: "rr.breathe")
        glow.opacity = 1

        // 眼睛图标
        let iconWrap = CALayer()
        let iconWrapSize: CGFloat = 160
        iconWrap.bounds = CGRect(x: 0, y: 0, width: iconWrapSize, height: iconWrapSize)
        iconWrap.position = iconCenter
        root.addSublayer(iconWrap)
        leadContentLayers.append(iconWrap)

        if let symbol = NSImage(systemSymbolName: "eye.fill", accessibilityDescription: "该休息眼睛了") {
            let cfg = NSImage.SymbolConfiguration(pointSize: 104, weight: .light)
                .applying(NSImage.SymbolConfiguration(paletteColors: [theme.titleColor.nsColor]))
            if let img = symbol.withSymbolConfiguration(cfg) {
                var proposed = CGRect(origin: .zero, size: img.size)
                if let cg = img.cgImage(forProposedRect: &proposed, context: nil, hints: nil) {
                    let iconLayer = CALayer()
                    iconLayer.bounds = CGRect(x: 0, y: 0, width: proposed.width, height: proposed.height)
                    iconLayer.position = CGPoint(x: iconWrapSize / 2, y: iconWrapSize / 2)
                    iconLayer.contents = cg
                    iconLayer.contentsScale = scale
                    iconLayer.contentsGravity = .resizeAspect
                    iconWrap.addSublayer(iconLayer)

                    let iconBreathe = CABasicAnimation(keyPath: "transform.scale")
                    iconBreathe.fromValue = 1.0
                    iconBreathe.toValue = 1.05
                    iconBreathe.duration = 2.6
                    iconBreathe.autoreverses = true
                    iconBreathe.repeatCount = .infinity
                    iconBreathe.beginTime = CACurrentMediaTime() + 1.2
                    iconBreathe.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                    iconLayer.add(iconBreathe, forKey: "rr.breathe")
                }
            }
        }

        fadeIn(iconWrap, delay: 0.18, duration: 0.5, rise: 0)

        let pop = CASpringAnimation(keyPath: "transform.scale")
        pop.fromValue = 0.68
        pop.toValue = 1.0
        pop.mass = 1.0
        pop.stiffness = 170
        pop.damping = 13
        pop.duration = pop.settlingDuration
        pop.beginTime = CACurrentMediaTime() + 0.18
        pop.fillMode = .backwards
        pop.isRemovedOnCompletion = false
        iconWrap.add(pop, forKey: "rr.popIn")
        iconWrap.transform = CATransform3DIdentity

        // 主副标题
        let titleLayer = textLayer(
            text: "该休息眼睛了",
            font: NSFont.systemFont(ofSize: 74, weight: .semibold),
            color: theme.titleColor.nsColor,
            kern: 5,
            width: w,
            center: titleCenter,
            lineHeight: 96,
            scale: scale
        )
        root.addSublayer(titleLayer)
        leadContentLayers.append(titleLayer)
        fadeIn(titleLayer, delay: 0.38, duration: 0.75, rise: 22)

        let subStr = showWellnessTip ? WellnessTips.randomTip() : "看向 6 米以外，让睫状肌松开"
        let subtitleLayer = textLayer(
            text: subStr,
            font: NSFont.systemFont(ofSize: 23, weight: .regular),
            color: theme.subtitleColor.nsColor,
            kern: 1.6,
            width: w,
            center: subtitleCenter,
            lineHeight: 38,
            scale: scale
        )
        root.addSublayer(subtitleLayer)
        leadContentLayers.append(subtitleLayer)
        fadeIn(subtitleLayer, delay: 0.55, duration: 0.75, rise: 18)

        // 进度条
        let barWidth: CGFloat = 320
        let barHeight: CGFloat = 4
        let barStart: TimeInterval = 0.85
        let barDuration = max(0.6, duration - barStart)

        let track = CALayer()
        track.bounds = CGRect(x: 0, y: 0, width: barWidth, height: barHeight)
        track.position = barCenter
        track.cornerRadius = barHeight / 2
        track.backgroundColor = NSColor(white: 1.0, alpha: 0.13).cgColor
        root.addSublayer(track)
        leadContentLayers.append(track)
        fadeIn(track, delay: 0.6, duration: 0.6, rise: 0)

        let fill = CALayer()
        fill.bounds = CGRect(x: 0, y: 0, width: barWidth, height: barHeight)
        fill.anchorPoint = CGPoint(x: 0, y: 0.5)
        fill.position = CGPoint(x: barCenter.x - barWidth / 2, y: barCenter.y)
        fill.cornerRadius = barHeight / 2
        fill.backgroundColor = theme.accent.nsColor.cgColor
        fill.opacity = 0
        root.addSublayer(fill)
        leadContentLayers.append(fill)

        let grow = CABasicAnimation(keyPath: "transform.scale.x")
        grow.fromValue = 0.001
        grow.toValue = 1.0
        grow.duration = barDuration
        grow.beginTime = CACurrentMediaTime() + barStart
        grow.fillMode = .backwards
        grow.isRemovedOnCompletion = false
        grow.timingFunction = CAMediaTimingFunction(name: .linear)
        fill.add(grow, forKey: "rr.progress")
        fill.transform = CATransform3DIdentity

        let fillFade = CABasicAnimation(keyPath: "opacity")
        fillFade.fromValue = 0
        fillFade.toValue = 1
        fillFade.duration = 0.5
        fillFade.beginTime = CACurrentMediaTime() + 0.6
        fillFade.fillMode = .backwards
        fillFade.isRemovedOnCompletion = false
        fill.add(fillFade, forKey: "rr.fillFadeIn")
        fill.opacity = 1

        // 底部提示（根据是否纯熄屏动态文案）
        let hintText = willForceSleepOnly
            ? "进度走完后熄灭显示器 · 按 Esc 取消 · 按 S 推迟 5 分钟"
            : "即将进入呼吸光晕放松画面 · 按 Esc 取消 · 按 S 推迟 5 分钟"
        let hintLayer = textLayer(
            text: hintText,
            font: NSFont.systemFont(ofSize: 12.5, weight: .regular),
            color: NSColor(white: 1.0, alpha: 0.34),
            kern: 1.8,
            width: w,
            center: CGPoint(x: w / 2, y: fromTop(h * 0.915)),
            lineHeight: 20,
            scale: scale
        )
        root.addSublayer(hintLayer)
        leadContentLayers.append(hintLayer)
        fadeIn(hintLayer, delay: 0.9, duration: 0.8, rise: 0)
    }

    private func textLayer(text: String,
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
        layer.add(opacity, forKey: "rr.fadeIn")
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
            layer.add(move, forKey: "rr.riseIn")
        }
    }

    // MARK: - 进入 4K 呼吸引擎 / 循环休息画面

    @discardableResult
    func enterRestLoop(countdownSeconds: Int = 0) -> Bool {
        guard !isLooping else { return true }
        guard let view = primaryWindow?.contentView,
              let root = view.layer else {
            return false
        }

        // 优先启用 4K 原生 Metal 实时呼吸引擎；若关闭或不可用，则退回经典 MP4 循环
        let startedMetal = preferProcedural && startProceduralMetal(in: view)
        let startedVideo = !startedMetal && startLoopVideo(in: view, root: root)
        guard startedMetal || startedVideo else {
            logDebug("呼吸引擎与循环影片均不可用，退回真熄屏")
            return false
        }

        isLooping = true
        loopEnteredAt = Date()

        // 淡出引导期按钮
        if let leadBtns = leadActionContainer {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.4
                leadBtns.animator().alphaValue = 0
            }, completionHandler: {
                leadBtns.removeFromSuperview()
            })
            leadActionContainer = nil
        }

        // 淡出引导期图层（背景层不动）
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.6)
        CATransaction.setAnimationTimingFunction(
            CAMediaTimingFunction(controlPoints: 0.4, 0.0, 0.6, 1.0))
        for layer in leadContentLayers {
            layer.removeAllAnimations()
            layer.opacity = 0
        }
        CATransaction.commit()

        let overlayRoot = startedMetal ? (metalView?.layer ?? root) : root

        if startedMetal {
            showBreathPhaseGuide(in: view, root: overlayRoot)
        }
        if showWellnessTip {
            showLoopWellnessTip(in: view, root: overlayRoot)
        }
        showLoopHint(in: view, root: overlayRoot)
        addLoopActionButtons(to: view)

        if countdownSeconds > 0 {
            showCountdown(in: view, root: overlayRoot, seconds: countdownSeconds)
            logDebug("休息倒计时启动：\(countdownSeconds)s（渲染器=\(startedMetal ? "Metal4K" : "MP4")，节律=\(pattern.displayName)）")
        }

        return true
    }

    private func startProceduralMetal(in view: NSView) -> Bool {
        guard let mv = BreathMetalView(frame: view.bounds, theme: theme, pattern: pattern) else {
            return false
        }
        mv.autoresizingMask = [.width, .height]
        mv.alphaValue = 0
        mv.onBreathSample = { [weak self] sample in
            self?.updateBreathPhaseLabel(sample)
        }
        view.addSubview(mv)
        metalView = mv
        mv.start()

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.85
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 0.61, 0.36, 1.0)
            mv.animator().alphaValue = 1.0
        }
        logDebug("4K Metal 呼吸引擎已启动（主题=\(theme.displayName)，节律=\(pattern.displayName)）")
        return true
    }

    private func startLoopVideo(in view: NSView, root: CALayer) -> Bool {
        guard let url = BreakOverlay.loopVideoURL else {
            return false
        }

        let item = AVPlayerItem(url: url)
        let player = AVQueuePlayer()
        player.isMuted = true
        player.actionAtItemEnd = .advance

        let vLayer = AVPlayerLayer(player: player)
        vLayer.frame = view.bounds
        vLayer.videoGravity = .resizeAspectFill
        vLayer.opacity = 0

        root.insertSublayer(vLayer, at: 1)

        let lp = AVPlayerLooper(player: player, templateItem: item)
        queuePlayer = player
        looper = lp
        videoLayer = vLayer
        player.play()

        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = 0.8
        fade.beginTime = CACurrentMediaTime() + 0.2
        fade.fillMode = .backwards
        fade.isRemovedOnCompletion = false
        fade.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 0.61, 0.36, 1.0)
        vLayer.add(fade, forKey: "rr.videoFadeIn")
        vLayer.opacity = 1

        logDebug("经典循环影片已启动：\(url.lastPathComponent)")
        return true
    }

    // MARK: - 呼吸引导文案 & 护眼贴士

    private func showBreathPhaseGuide(in view: NSView, root: CALayer) {
        let w = view.bounds.width
        let h = view.bounds.height
        let scale = view.window?.backingScaleFactor ?? 2.0

        let tag = textLayer(
            text: "\(pattern.displayName) · \(theme.displayName)",
            font: NSFont.systemFont(ofSize: 13, weight: .medium),
            color: theme.accent.nsColor(alpha: 0.62),
            kern: 2.0,
            width: w,
            center: CGPoint(x: w / 2, y: h - h * 0.14),
            lineHeight: 22,
            scale: scale
        )
        root.addSublayer(tag)
        breathPatternTagLayer = tag
        fadeIn(tag, delay: 0.6, duration: 0.8, rise: 0)

        let phase = textLayer(
            text: "慢慢吸气",
            font: NSFont.systemFont(ofSize: 28, weight: .light),
            color: theme.titleColor.nsColor(alpha: 0.88),
            kern: 5.0,
            width: w,
            center: CGPoint(x: w / 2, y: h - h * 0.635),
            lineHeight: 40,
            scale: scale
        )
        root.addSublayer(phase)
        breathPhaseLayer = phase
        fadeIn(phase, delay: 0.55, duration: 0.9, rise: 8)
    }

    private func updateBreathPhaseLabel(_ sample: BreathSample) {
        guard let layer = breathPhaseLayer else { return }
        let text = "\(sample.phaseTitle)  ·  \(sample.phaseSecondsLeft)s"
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.string = NSAttributedString(string: text, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 26, weight: .light),
            .foregroundColor: theme.titleColor.nsColor(alpha: 0.86),
            .kern: 3.5
        ])
        CATransaction.commit()
    }

    private func showLoopWellnessTip(in view: NSView, root: CALayer) {
        let w = view.bounds.width
        let h = view.bounds.height
        let scale = view.window?.backingScaleFactor ?? 2.0
        let tip = textLayer(
            text: WellnessTips.randomTip(),
            font: NSFont.systemFont(ofSize: 14.5, weight: .regular),
            color: theme.subtitleColor.nsColor(alpha: 0.72),
            kern: 1.2,
            width: w,
            center: CGPoint(x: w / 2, y: h - h * 0.795),
            lineHeight: 24,
            scale: scale
        )
        root.addSublayer(tip)
        tipLayer = tip
        fadeIn(tip, delay: 0.8, duration: 1.0, rise: 0)
    }

    private func showLoopHint(in view: NSView, root: CALayer) {
        let h = view.bounds.height
        let hint = textLayer(
            text: "跟着光晕慢慢呼吸 · 持续活动鼠标或按 Esc 结束",
            font: NSFont.systemFont(ofSize: 12.5, weight: .regular),
            color: NSColor(white: 1.0, alpha: 0.34),
            kern: 1.8,
            width: view.bounds.width,
            center: CGPoint(x: view.bounds.width / 2, y: h - h * 0.865),
            lineHeight: 20,
            scale: view.window?.backingScaleFactor ?? 2.0
        )
        root.addSublayer(hint)
        fadeIn(hint, delay: 0.7, duration: 0.9, rise: 0)
    }

    // MARK: - 休息倒计时

    private func showCountdown(in view: NSView, root: CALayer, seconds: Int) {
        countdownDeadline = Date().addingTimeInterval(TimeInterval(seconds))
        countdownLastShown = -1
        countdownFinished = false

        let h = view.bounds.height
        let layer = textLayer(
            text: countdownText(seconds),
            font: countdownFont,
            color: breakCountdownColor,
            kern: 1.5,
            width: view.bounds.width,
            center: CGPoint(x: view.bounds.width / 2, y: h - h * 0.725),
            lineHeight: 48,
            scale: view.window?.backingScaleFactor ?? 2.0
        )
        root.addSublayer(layer)
        countdownLayer = layer
        fadeIn(layer, delay: 0.55, duration: 0.9, rise: 0)

        countdownTimer?.invalidate()
        countdownTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            self?.tickCountdown()
        }
        RunLoop.main.add(countdownTimer!, forMode: .common)
    }

    private var countdownFont: NSFont {
        NSFont.monospacedDigitSystemFont(ofSize: 36, weight: .light)
    }

    private var breakCountdownColor: NSColor {
        theme.titleColor.nsColor(alpha: 0.68)
    }

    private func countdownText(_ seconds: Int) -> String {
        let total = max(0, seconds)
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    private func setCountdownText(_ str: String) {
        guard let layer = countdownLayer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.string = NSAttributedString(string: str, attributes: [
            .font: countdownFont,
            .foregroundColor: breakCountdownColor,
            .kern: 1.5
        ])
        CATransaction.commit()
    }

    private func tickCountdown() {
        guard !countdownFinished, let deadline = countdownDeadline else { return }
        let remain = max(0, Int(ceil(deadline.timeIntervalSinceNow)))
        guard remain != countdownLastShown else { return }
        countdownLastShown = remain
        setCountdownText(countdownText(remain))

        if remain <= 0 {
            finishCountdown()
        }
    }

    private func finishCountdown() {
        countdownFinished = true
        countdownTimer?.invalidate()
        countdownTimer = nil

        if let view = primaryWindow?.contentView,
           let old = countdownLayer,
           let parent = old.superlayer {
            let done = textLayer(
                text: "休息完成",
                font: countdownFont,
                color: theme.accent.nsColor(alpha: 0.92),
                kern: 3.0,
                width: view.bounds.width,
                center: old.position,
                lineHeight: 48,
                scale: view.window?.backingScaleFactor ?? 2.0
            )
            parent.addSublayer(done)
            fadeIn(done, delay: 0, duration: 0.45, rise: 0)

            CATransaction.begin()
            CATransaction.setAnimationDuration(0.45)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeInEaseOut))
            old.opacity = 0
            CATransaction.commit()

            countdownLayer = done
        }

        logDebug("休息倒计时结束，准备收起休息画面")
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
            self?.onExitLoop?()
        }
    }

    private func stopCountdown() {
        countdownTimer?.invalidate()
        countdownTimer = nil
        countdownLayer?.removeFromSuperlayer()
        countdownLayer = nil
        countdownDeadline = nil
        countdownLastShown = -1
        countdownFinished = false
    }

    private func stopRestVisuals() {
        metalView?.stop()
        metalView?.removeFromSuperview()
        metalView = nil
        breathPhaseLayer?.removeFromSuperlayer()
        breathPhaseLayer = nil
        breathPatternTagLayer?.removeFromSuperlayer()
        breathPatternTagLayer = nil
        tipLayer?.removeFromSuperlayer()
        tipLayer = nil

        queuePlayer?.pause()
        if let vLayer = videoLayer {
            vLayer.removeAllAnimations()
            vLayer.removeFromSuperlayer()
        }
        videoLayer = nil
        looper = nil
        queuePlayer = nil
    }
}
