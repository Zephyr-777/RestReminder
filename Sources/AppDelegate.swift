import Cocoa
import SwiftUI
import AVFoundation

// MARK: - 控制中心风格下拉面板窗口（彻底规避 macOS 27 下 NSPopover 顶出菜单栏的定位 Bug）
private final class DashboardPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

// MARK: - App Delegate (v2.0)
class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {

    var statusItem: NSStatusItem!
    private var dashboardPanel: DashboardPanel!
    private var dashboardHostingView: NSHostingView<PopoverView>!
    var settingsWindow: NSWindow?
    var outsideClickMonitor: Any?
    var localKeyMonitor: Any?
    var timer: Timer?

    private var isDashboardShown: Bool {
        dashboardPanel?.isVisible == true
    }

    /// 响应式状态中心（Popover 与 Settings 共用）
    let appState = AppState()

    // 计时状态（秒）
    var activeSeconds: Int = 0
    var microBreakActiveSeconds: Int = 0
    var isManualPaused: Bool = false
    var isReminding: Bool = false

    // 手动专注免打扰（如 30m / 1h）
    var manualDNDUntil: Date?

    // 兜底自主休息阈值（屏幕常亮无操作 15 分钟）
    let restThresholdSeconds: Double = 900.0

    // 在场 & 智能上下文判定
    var presence: Presence = .focusing
    var mediaPlaying: Bool = false
    var smartContext: SmartContextSnapshot = SmartContextSnapshot()
    var lastContextCheck: Date = .distantPast
    var lastIdleTime: Double = 0.0
    var lastIconState: String = ""
    var lastMenuBarTitle: String = ""

    // 智能免打扰延迟补休队列
    var deferredBreak: PreBreakKind?
    var dndClearBufferTicks: Int = 0
    var hasRecordedCurrentDeferral: Bool = false

    /// 眨眼节律提醒
    let blinkReminder = BlinkReminder()

    // 弹窗 & 遮罩引用
    var preBreakBanner: PreBreakBanner?
    var microOverlay: MicroBreakOverlay?
    var isInMicroBreak: Bool = false

    var overlay: BreakOverlay?
    var pendingResetAfterSleep: Bool = false
    var inRestLoop: Bool = false
    var restLoopResumeTicks: Int = 0
    var restLoopIsPreview: Bool = false

    // MARK: 便捷属性（直接桥接 AppState / AppDefaults）

    var microBreakEnabled: Bool { appState.microBreakEnabled }
    var microBreakIntervalMinutes: Int { appState.microBreakIntervalMinutes }
    var microBreakDurationSeconds: Int { appState.microBreakDurationSeconds }
    var microGraceSeconds: Int { appState.microGraceSeconds }
    var longBreakEnabled: Bool { appState.longBreakEnabled }
    var targetMinutes: Int { appState.targetMinutes }
    var restCountdownMinutes: Int { appState.restCountdownMinutes }
    var sleepLeadSeconds: Int { appState.sleepLeadSeconds }
    var forceSleepEnabled: Bool { appState.forceSleepEnabled }
    var loopVideoEnabled: Bool { appState.loopVideoEnabled }
    var soundEnabled: Bool { appState.soundEnabled }
    var voiceEnabled: Bool { appState.voiceEnabled }
    var awayThresholdSeconds: Double { Double(appState.awayThresholdMinutes * 60) }

    // MARK: - 生命周期

    func applicationWillTerminate(_ notification: Notification) {
        Stats.shared.flush(force: true)
        removeOutsideClickMonitor()
        logDebug("applicationWillTerminate: 统计已落盘")
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 确保配置统一迁移完成
        _ = AppDefaults.store
        logDebug("applicationDidFinishLaunching v2.0 start")

        bindAppStateActions()
        appState.autostartEnabled = checkAutostartInstalled()

        setupStatusItem()
        setupPopover()

        blinkReminder.buttonProvider = { [weak self] in self?.statusItem.button }
        blinkReminder.didFinishBlink = { [weak self] in
            guard let self = self else { return }
            self.lastIconState = ""
            self.updateStatusIcon()
        }

        syncAppState()
        startTimer()

        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
            guard let self = self else { return }
            let win = self.statusItem.button?.window
            let f = win?.frame ?? .zero
            logDebug("StatusItem ready: win=(\(f.origin.x),\(f.origin.y) \(f.width)x\(f.height)) screen=\(String(describing: win?.screen?.localizedName)) isVisible=\(self.statusItem.isVisible)")
        }

        let launchScript = """
        display notification "RestReminder 2.0 已在右上角状态栏就绪（左键仪表盘 · 右键快捷菜单）👁" with title "休息提醒 2.0 ☕️"
        """
        runAppleScript(launchScript)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        logDebug("applicationShouldHandleReopen triggered")
        showPopover()
        return true
    }

    // MARK: - 绑定 AppState 动作

    private func bindAppStateActions() {
        appState.onSettingsChanged = { [weak self] in
            guard let self = self else { return }
            self.presence = self.evaluatePresence(idleSec: self.lastIdleTime)
            self.lastIconState = ""
            self.updateStatusIcon()
            self.syncAppState()
        }
        appState.onStartLongBreak = { [weak self] in
            self?.closePopover()
            self?.startLongBreakNowAction()
        }
        appState.onStartMicroBreak = { [weak self] in
            self?.closePopover()
            self?.presentMicroBreakOverlay()
        }
        appState.onSnoozeNextBreak = { [weak self] mins in
            self?.snoozeUpcomingBreak(minutes: mins)
        }
        appState.onResetTimers = { [weak self] in
            self?.resetTimerAction()
        }
        appState.onTogglePause = { [weak self] in
            self?.togglePauseAction()
        }
        appState.onSetManualDND = { [weak self] mins in
            self?.setManualDND(minutes: mins)
        }
        appState.onPreviewMicro = { [weak self] in
            self?.closePopover()
            self?.presentMicroBreakOverlay(isPreview: true)
        }
        appState.onPreviewLong = { [weak self] in
            self?.closePopover()
            self?.presentSleepOverlay(forceSleep: false)
        }
        appState.onPreviewBlink = { [weak self] in
            self?.closePopover()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                self?.blinkReminder.fire(manual: true)
            }
        }
        appState.onPreviewBanner = { [weak self] in
            self?.closePopover()
            self?.presentPreBreakBanner(kind: .micro, preview: true)
        }
        appState.onOpenTodayReport = { [weak self] in
            self?.closePopover()
            self?.openTodayReportAction()
        }
        appState.onOpenYesterdayReport = { [weak self] in
            self?.closePopover()
            self?.openYesterdayReportAction()
        }
        appState.onRevealReportsFolder = { [weak self] in
            self?.closePopover()
            self?.revealReportsFolderAction()
        }
        appState.onRevealDataFolder = { [weak self] in
            self?.closePopover()
            Paths.ensure(Paths.support)
            NSWorkspace.shared.open(URL(fileURLWithPath: Paths.support))
        }
        appState.onOpenSettings = { [weak self] in
            self?.openSettingsWindow()
        }
        appState.onOpenLogs = { [weak self] in
            self?.closePopover()
            Paths.ensure(Paths.logs)
            if FileManager.default.fileExists(atPath: Paths.logFile) {
                NSWorkspace.shared.open(URL(fileURLWithPath: Paths.logFile))
            } else {
                NSWorkspace.shared.open(URL(fileURLWithPath: Paths.logs))
            }
        }
        appState.onToggleAutostart = { [weak self] enable in
            guard let self = self else { return }
            if enable {
                self.installAutostart()
            } else {
                self.uninstallAutostart()
            }
            self.appState.autostartEnabled = self.checkAutostartInstalled()
        }
        appState.onResetDefaults = { [weak self] in
            self?.resetAllPreferences()
        }
        appState.onQuit = { [weak self] in
            self?.quitAction()
        }
    }

    // MARK: - 状态栏与 Popover / 右键快捷菜单

    func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.target = self
            button.action = #selector(statusItemClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        updateStatusIcon()
    }

    func setupPopover() {
        let hosting = NSHostingView(rootView: PopoverView(state: appState))
        hosting.autoresizingMask = [.width, .height]
        hosting.wantsLayer = true
        hosting.layer?.cornerRadius = 18
        hosting.layer?.masksToBounds = true
        dashboardHostingView = hosting

        let panel = DashboardPanel(
            contentRect: NSRect(x: 0, y: 0, width: 356, height: 480),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = false
        // 高于普通窗口和 Dock，低于弹出菜单（.popUpMenu=101）和全屏休息遮罩（1400/1500）
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.contentView = hosting
        dashboardPanel = panel
    }

    @objc func statusItemClicked(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            togglePopover()
            return
        }
        let isRightClick = event.type == .rightMouseUp
            || (event.type == .leftMouseUp && event.modifierFlags.contains(.control))

        if isRightClick {
            closePopover()
            showQuickContextMenu()
        } else {
            togglePopover()
        }
    }

    func togglePopover() {
        if isDashboardShown {
            closePopover()
        } else {
            showPopover()
        }
    }

    func showPopover() {
        refreshLiveContextNow()
        syncAppState()

        let finalFrame = computeDashboardFrame()
        var startFrame = finalFrame
        startFrame.origin.y += 8

        dashboardHostingView.frame = NSRect(origin: .zero, size: finalFrame.size)
        dashboardPanel.setFrame(startFrame, display: false)
        dashboardPanel.alphaValue = 0
        dashboardPanel.orderFrontRegardless()
        dashboardPanel.makeKey()
        dashboardPanel.invalidateShadow()

        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.16
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 0.85, 0.36, 1.0)
            dashboardPanel.animator().setFrame(finalFrame, display: true)
            dashboardPanel.animator().alphaValue = 1.0
        }, completionHandler: { [weak self] in
            self?.dashboardPanel.invalidateShadow()
        })

        installOutsideClickMonitor()
        logDebug("DashboardPanel shown: frame=(\(Int(finalFrame.origin.x)),\(Int(finalFrame.origin.y)) \(Int(finalFrame.width))x\(Int(finalFrame.height)))")
    }

    private func computeDashboardFrame() -> NSRect {
        dashboardHostingView.layoutSubtreeIfNeeded()
        let fitting = dashboardHostingView.fittingSize
        let panelW = max(356.0, ceil(fitting.width))
        let panelH = max(360.0, ceil(fitting.height))

        let btnWinFrame = statusItem.button?.window?.frame
        let targetScreen = statusItem.button?.window?.screen
            ?? NSScreen.screens.first { btnWinFrame != nil && $0.frame.intersects(btnWinFrame!) }
            ?? NSScreen.main
            ?? NSScreen.screens.first

        let visible = targetScreen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 870)
        let anchorMidX = btnWinFrame?.midX ?? (visible.maxX - panelW / 2 - 12)
        let x = min(max(anchorMidX - panelW / 2, visible.minX + 8), visible.maxX - panelW - 8)

        // 顶部严格定位在菜单栏下方 6pt，确保任何情况下都不会被菜单栏裁切或顶出屏幕上沿
        let menuBarBottom = btnWinFrame?.minY ?? visible.maxY
        let topY = min(visible.maxY, menuBarBottom) - 6
        let y = max(visible.minY + 8, topY - panelH)
        return NSRect(x: round(x), y: round(y), width: panelW, height: panelH)
    }

    private func repositionDashboardIfHeightChanged() {
        guard isDashboardShown else { return }
        let next = computeDashboardFrame()
        if abs(next.height - dashboardPanel.frame.height) > 2 || abs(next.origin.y - dashboardPanel.frame.origin.y) > 2 {
            dashboardPanel.setFrame(next, display: true, animate: false)
        }
    }

    func closePopover() {
        removeOutsideClickMonitor()
        guard isDashboardShown else { return }
        dashboardPanel.orderOut(nil)
    }

    private func installOutsideClickMonitor() {
        removeOutsideClickMonitor()
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self = self, self.isDashboardShown else { return }
            let loc = NSEvent.mouseLocation
            // 点击状态栏图标本身交给 statusItemClicked 自行切换，避免关完又立刻打开
            if let btnWin = self.statusItem.button?.window, btnWin.frame.contains(loc) {
                return
            }
            if !self.dashboardPanel.frame.contains(loc) {
                self.closePopover()
            }
        }
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self = self, self.isDashboardShown else { return event }
            if event.keyCode == 53 { // Esc
                self.closePopover()
                return nil
            }
            return event
        }
    }

    private func removeOutsideClickMonitor() {
        if let m = outsideClickMonitor {
            NSEvent.removeMonitor(m)
            outsideClickMonitor = nil
        }
        if let km = localKeyMonitor {
            NSEvent.removeMonitor(km)
            localKeyMonitor = nil
        }
    }

    /// 右键点击状态栏图标时弹出极简原生快捷菜单
    private func showQuickContextMenu() {
        refreshLiveContextNow()
        syncAppState()

        let menu = NSMenu()
        menu.delegate = self

        let statusLine = NSMenuItem(title: "👁 \(appState.statusBadgeTitle)", action: nil, keyEquivalent: "")
        statusLine.isEnabled = false
        menu.addItem(statusLine)

        let countdownLine = NSMenuItem(
            title: "微休剩 \(TimeFormatters.mmss(appState.microRemainingSeconds)) · 大休剩 \(TimeFormatters.mmss(appState.longRemainingSeconds))",
            action: nil,
            keyEquivalent: ""
        )
        countdownLine.isEnabled = false
        menu.addItem(countdownLine)

        menu.addItem(NSMenuItem.separator())

        let restSuffix = restCountdownMinutes > 0 ? "\(restCountdownMinutes) 分钟" : "不限时"
        let longItem = NSMenuItem(title: "☕️ 立即大休（\(restSuffix)）", action: #selector(startLongBreakNowAction), keyEquivalent: "b")
        longItem.target = self
        longItem.isEnabled = appState.canStartBreakNow
        menu.addItem(longItem)

        let microItem = NSMenuItem(title: "🌱 立即微休（\(microBreakDurationSeconds) 秒）", action: #selector(startMicroBreakNowAction), keyEquivalent: "m")
        microItem.target = self
        microItem.isEnabled = appState.canStartBreakNow
        menu.addItem(microItem)

        let snoozeItem = NSMenuItem(title: "⏱️ 推迟 5 分钟", action: #selector(snooze5MinutesAction), keyEquivalent: "")
        snoozeItem.target = self
        menu.addItem(snoozeItem)

        let resetItem = NSMenuItem(title: "🔄 重新计时 / 我已休息", action: #selector(resetTimerAction), keyEquivalent: "r")
        resetItem.target = self
        menu.addItem(resetItem)

        let pauseItem = NSMenuItem(title: isManualPaused ? "▶️ 恢复提醒" : "⏸️ 暂停提醒", action: #selector(togglePauseAction), keyEquivalent: "p")
        pauseItem.target = self
        menu.addItem(pauseItem)

        menu.addItem(NSMenuItem.separator())

        let reportItem = NSMenuItem(title: "📊 打开今日用眼报告", action: #selector(openTodayReportAction), keyEquivalent: "d")
        reportItem.target = self
        menu.addItem(reportItem)

        let settingsItem = NSMenuItem(title: "⚙️ 偏好设置…", action: #selector(openSettingsAction), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(NSMenuItem.separator())

        let quitItem = NSMenuItem(title: "🚪 退出 RestReminder", action: #selector(quitAction), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
        statusItem.button?.performClick(nil)
    }

    func menuDidClose(_ menu: NSMenu) {
        // 清理临时右键菜单，确保下次左键仍打开 SwiftUI Popover
        if statusItem.menu === menu {
            statusItem.menu = nil
        }
    }

    // MARK: - 独立设置窗口

    func openSettingsWindow() {
        closePopover()
        syncAppState()

        if settingsWindow == nil {
            let win = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 680, height: 530),
                styleMask: [.titled, .closable, .miniaturizable],
                backing: .buffered,
                defer: false
            )
            win.title = "RestReminder 2.0 偏好设置"
            win.isReleasedWhenClosed = false
            win.center()
            win.contentViewController = NSHostingController(rootView: SettingsView(state: appState))
            settingsWindow = win
        }

        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    // MARK: - 状态栏图标更新

    func updateStatusIcon() {
        guard let button = statusItem.button else { return }
        if blinkReminder.isAnimating { return }

        let isAway: Bool
        if isManualPaused {
            isAway = true
        } else if case .away = presence {
            isAway = true
        } else {
            isAway = false
        }

        let isDND = activeDNDReasonNow() != nil || isManualDNDActive

        let stateKey: String
        if isInMicroBreak {
            stateKey = "micro_resting"
        } else if isReminding || inRestLoop {
            stateKey = "resting"
        } else if isDND {
            stateKey = "dnd"
        } else if isAway {
            stateKey = "away"
        } else {
            stateKey = "focus"
        }

        // 可选菜单栏紧凑倒计时文字
        let desiredTitle: String
        if appState.showCountdownInMenuBar && stateKey == "focus" {
            let nextMin: Int
            if microBreakEnabled && longBreakEnabled {
                nextMin = max(1, (min(appState.microRemainingSeconds, appState.longRemainingSeconds) + 59) / 60)
            } else if microBreakEnabled {
                nextMin = max(1, (appState.microRemainingSeconds + 59) / 60)
            } else if longBreakEnabled {
                nextMin = max(1, (appState.longRemainingSeconds + 59) / 60)
            } else {
                nextMin = 0
            }
            desiredTitle = nextMin > 0 ? " \(nextMin)m" : ""
        } else {
            desiredTitle = ""
        }

        if stateKey == lastIconState && desiredTitle == lastMenuBarTitle {
            return
        }

        let symbolName: String
        let accessibilityText: String
        switch stateKey {
        case "micro_resting":
            symbolName = "eye.circle.fill"
            accessibilityText = "微休息中 · 泪膜重涂"
        case "resting":
            symbolName = "eye.trianglebadge.exclamationmark.fill"
            accessibilityText = "大休息中 · 眺望远方"
        case "dnd":
            symbolName = "eye.slash.fill"
            accessibilityText = "智能免打扰 / 会议避让中"
        case "away":
            symbolName = "eye.half.closed.fill"
            accessibilityText = "已暂停计时"
        default:
            symbolName = "eye.fill"
            accessibilityText = "护眼计时中"
        }

        let symbolConfig = NSImage.SymbolConfiguration(pointSize: 15.5, weight: .medium)
        if let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: accessibilityText)?
            .withSymbolConfiguration(symbolConfig) {
            image.isTemplate = true
            button.image = image
            button.title = desiredTitle
            button.imagePosition = desiredTitle.isEmpty ? .imageOnly : .imageLeading
            button.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
            button.toolTip = accessibilityText
            lastIconState = stateKey
            lastMenuBarTitle = desiredTitle
        } else {
            button.image = nil
            button.title = isInMicroBreak ? "🌱" : (isReminding ? "☕️" : (isAway ? "💤" : "👁"))
        }
    }

    // MARK: - 同步到 SwiftUI State

    private func syncAppState() {
        appState.presence = presence
        appState.isManualPaused = isManualPaused
        appState.manualDNDUntil = isManualDNDActive ? manualDNDUntil : nil
        appState.smartContext = smartContext
        appState.activeDNDReason = activeDNDReasonNow()
        appState.deferredBreakKind = deferredBreak

        appState.isReminding = isReminding
        appState.isInMicroBreak = isInMicroBreak
        appState.inRestLoop = inRestLoop
        appState.isPreBreakBannerShowing = preBreakBanner != nil

        appState.microActiveSeconds = microBreakActiveSeconds
        appState.longActiveSeconds = activeSeconds
        appState.blinkSecondsLeft = Int(blinkReminder.secondsUntilNext.rounded())
        appState.blinkProgress = blinkReminder.progress

        appState.lastIdleSeconds = Int(lastIdleTime)
        appState.mediaPlaying = mediaPlaying
        appState.displayAsleep = PresenceDetector.isDisplayAsleep()
        appState.today = Stats.shared.todaySnapshot
        appState.refreshThemeDerived()
        if isDashboardShown {
            repositionDashboardIfHeightChanged()
        }
    }

    // MARK: - 核心定时器循环（每秒）

    func startTimer() {
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(timer!, forMode: .common)
    }

    private var isManualDNDActive: Bool {
        guard let until = manualDNDUntil else { return false }
        if Date() >= until {
            manualDNDUntil = nil
            return false
        }
        return true
    }

    private func activeDNDReasonNow() -> SmartDNDReason? {
        if isManualDNDActive { return .manualFocus }
        guard appState.smartDNDEnabled else { return nil }
        return smartContext.activeReason(
            avoidCamera: appState.smartDNDAvoidCamera,
            avoidMic: appState.smartDNDAvoidMic,
            avoidFullscreen: appState.smartDNDAvoidFullscreen
        )
    }

    private func refreshLiveContextNow() {
        mediaPlaying = PresenceDetector.hasDisplaySleepAssertion()
        smartContext = SmartContextDetector.sample()
        lastContextCheck = Date()
        if !isManualPaused {
            presence = evaluatePresence(idleSec: lastIdleTime)
        }
    }

    func evaluatePresence(idleSec: Double) -> Presence {
        if PresenceDetector.isDisplayAsleep() { return .away(reason: .screenOff) }
        if PresenceDetector.isScreenLocked() { return .away(reason: .locked) }
        if mediaPlaying { return .watching }
        if idleSec >= restThresholdSeconds { return .away(reason: .rested) }
        if idleSec >= awayThresholdSeconds { return .away(reason: .noInput) }
        return .focusing
    }

    func tick() {
        let idleSec = PresenceDetector.getIdleSeconds()
        lastIdleTime = idleSec

        // 断言与智能上下文检测每 2 秒采样一次，保持极低 CPU 占用
        if Date().timeIntervalSince(lastContextCheck) >= 2.0 {
            mediaPlaying = PresenceDetector.hasDisplaySleepAssertion()
            smartContext = SmartContextDetector.sample()
            lastContextCheck = Date()
        }

        // 处理调试标志文件
        if handleDebugFlags() {
            syncAppState()
            return
        }

        // 微休息全屏指引中
        if isInMicroBreak {
            updateStatusIcon()
            if isDashboardShown { syncAppState() }
            return
        }

        // 循环休息画面中
        if inRestLoop {
            let exitFlag = "/tmp/rr_exitloop.flag"
            if FileManager.default.fileExists(atPath: exitFlag) {
                try? FileManager.default.removeItem(atPath: exitFlag)
                logDebug("调试：收到退出休息的指令")
                exitRestLoop()
                return
            }

            // 刚切进循环画面前 3 秒忽略鼠标余动，防止误退出
            let elapsedInLoop = Date().timeIntervalSince(overlay?.loopEnteredAt ?? Date.distantPast)
            if elapsedInLoop >= 3.0 && idleSec < 1.0 {
                restLoopResumeTicks += 1
                if restLoopResumeTicks >= 2 {
                    exitRestLoop()
                }
            } else {
                restLoopResumeTicks = 0
            }
            updateStatusIcon()
            if isDashboardShown { syncAppState() }
            return
        }

        // 熄屏后等待唤醒
        if pendingResetAfterSleep {
            let screenBack = !PresenceDetector.isDisplayAsleep() && !PresenceDetector.isScreenLocked()
            if screenBack && idleSec < 3 {
                pendingResetAfterSleep = false
                activeSeconds = 0
                microBreakActiveSeconds = 0
                isReminding = false
                deferredBreak = nil
                hasRecordedCurrentDeferral = false
                presence = .focusing
                Stats.shared.longBreakEnded(preview: false)
                logDebug("检测到已从熄屏唤醒，大休与微休计时自动重置")
                updateStatusIcon()
                if isDashboardShown { syncAppState() }
            }
            return
        }

        if isManualPaused {
            presence = .focusing
            Stats.shared.recordPaused()
            updateStatusIcon()
            if isDashboardShown { syncAppState() }
            return
        }

        // 在场判定
        let newPresence = evaluatePresence(idleSec: idleSec)
        if newPresence != presence {
            logDebug("在场判定: \(presence) → \(newPresence) [无输入 \(Int(idleSec))s · 媒体 \(mediaPlaying ? "有" : "无") · 摄像头 \(smartContext.cameraActive ? "用" : "无") · 麦克风 \(smartContext.micActive ? "用" : "无")]")
            presence = newPresence
            updateStatusIcon()
        }

        switch presence {
        case .away(let reason):
            switch reason {
            case .screenOff, .locked:
                preBreakBanner?.dismiss(animated: false)
                preBreakBanner = nil
                if !pendingResetAfterSleep {
                    pendingResetAfterSleep = true
                    logDebug("\(reason.rawValue)，转入等待唤醒；唤醒后重新计时")
                }
                Stats.shared.recordAway(hardBreak: true)
            case .rested:
                if activeSeconds > 0 || microBreakActiveSeconds > 0 {
                    activeSeconds = 0
                    microBreakActiveSeconds = 0
                    isReminding = false
                    deferredBreak = nil
                    hasRecordedCurrentDeferral = false
                    logDebug("长时间无操作且屏幕常亮，判定已休息，计时清零")
                }
                Stats.shared.recordAway(hardBreak: true)
            case .noInput:
                Stats.shared.recordAway(hardBreak: false)
            }
            updateStatusIcon()
            if isDashboardShown { syncAppState() }
            return

        case .focusing, .watching:
            break
        }

        if isReminding {
            updateStatusIcon()
            if isDashboardShown { syncAppState() }
            return
        }

        // 正在看屏幕：记账 + 推进眨眼与双轨计时
        Stats.shared.recordFocus()

        let dndReason = activeDNDReasonNow()
        if dndReason == nil {
            blinkReminder.tick(active: true)
        }

        if microBreakEnabled {
            microBreakActiveSeconds += 1
        }
        if longBreakEnabled {
            activeSeconds += 1
        }

        // 若预热悬浮条正在展示，则由它来倒计时决定下一步，不重复触发
        if preBreakBanner != nil {
            updateStatusIcon()
            if isDashboardShown { syncAppState() }
            return
        }

        // 若此前因会议/通话/全屏智能延后了休息，且现在已退出免打扰场景：
        // 等待 10 秒缓冲再温和提醒，避免刚挂电话立刻被糊脸
        if let pendingKind = deferredBreak {
            if dndReason == nil {
                dndClearBufferTicks += 1
                if dndClearBufferTicks >= 10 {
                    deferredBreak = nil
                    dndClearBufferTicks = 0
                    hasRecordedCurrentDeferral = false
                    logDebug("智能避让场景结束，准备补休：\(pendingKind)")
                    dispatchBreak(kind: pendingKind)
                    syncAppState()
                    return
                }
            } else {
                dndClearBufferTicks = 0
            }
            updateStatusIcon()
            if isDashboardShown { syncAppState() }
            return
        }

        let preLead = appState.preBreakWarningEnabled ? appState.preBreakWarningSeconds : 0

        // 优先级 1：大休息（开启预热条时提前 preLead 秒浮出，刚好在倒计时归零时切入休息）
        if longBreakEnabled {
            let longTarget = targetMinutes * 60
            let longTriggerAt = max(1, longTarget - preLead)
            if dndReason != nil {
                if activeSeconds >= longTarget {
                    deferBreak(kind: .long, reason: dndReason!)
                    syncAppState()
                    return
                }
            } else if activeSeconds >= longTriggerAt {
                dispatchBreak(kind: .long)
                syncAppState()
                return
            }
        }

        // 优先级 2：微休息（开启预热条时提前 preLead 秒浮出，刚好在倒计时归零时切入微休息）
        if microBreakEnabled {
            let microTarget = microBreakIntervalMinutes * 60
            let microTriggerAt = max(1, microTarget - preLead)
            if dndReason != nil {
                if microBreakActiveSeconds >= microTarget {
                    deferBreak(kind: .micro, reason: dndReason!)
                    syncAppState()
                    return
                }
            } else if microBreakActiveSeconds >= microTriggerAt {
                dispatchBreak(kind: .micro)
                syncAppState()
                return
            }
        }

        updateStatusIcon()
        if isDashboardShown || settingsWindow?.isVisible == true {
            syncAppState()
        }
    }

    // MARK: - 调度分发（支持休息前悬浮预热条 + 智能免打扰）

    private func deferBreak(kind: PreBreakKind, reason: SmartDNDReason) {
        if deferredBreak == nil || kind == .long {
            deferredBreak = kind
        }
        dndClearBufferTicks = 0
        if !hasRecordedCurrentDeferral {
            hasRecordedCurrentDeferral = true
            Stats.shared.recordDNDDeferral()
            logDebug("智能避让生效（\(reason.label)），已将\(kind == .long ? "大休息" : "微休息")延后")
        }
        updateStatusIcon()
    }

    private func dispatchBreak(kind: PreBreakKind) {
        if appState.preBreakWarningEnabled {
            presentPreBreakBanner(kind: kind, preview: false)
        } else {
            executeBreakNow(kind: kind)
        }
    }

    private func executeBreakNow(kind: PreBreakKind) {
        switch kind {
        case .micro:
            microBreakActiveSeconds = 0
            presentMicroBreakOverlay(isPreview: false)
        case .long:
            microBreakActiveSeconds = 0
            triggerReminder()
        }
    }

    func presentPreBreakBanner(kind: PreBreakKind, preview: Bool) {
        preBreakBanner?.dismiss(animated: false)
        let lead = appState.preBreakWarningSeconds
        let banner = PreBreakBanner(kind: kind, leadSeconds: lead)
        preBreakBanner = banner
        banner.onDecision = { [weak self] action in
            guard let self = self else { return }
            self.preBreakBanner = nil
            if preview {
                logDebug("预热条预览决策：\(action)")
                self.syncAppState()
                return
            }
            switch action {
            case .startNow:
                self.executeBreakNow(kind: kind)
            case .snooze(let mins):
                self.applySnooze(kind: kind, minutes: mins)
            case .skip:
                if kind == .micro {
                    Stats.shared.microBreakSkippedFromBanner()
                    self.microBreakActiveSeconds = 0
                    logDebug("预热条跳过本次微休息")
                } else {
                    Stats.shared.longBreakSkipped(fromBanner: true)
                    self.activeSeconds = 0
                    self.microBreakActiveSeconds = 0
                    logDebug("预热条跳过本次大休息")
                }
            }
            self.updateStatusIcon()
            self.syncAppState()
        }
        banner.present()
        logDebug("展示休息前悬浮预热条（类型=\(kind)，提前=\(lead)s，预览=\(preview)）")
    }

    private func applySnooze(kind: PreBreakKind, minutes: Int) {
        let secs = minutes * 60
        switch kind {
        case .micro:
            Stats.shared.microBreakSnoozed()
            microBreakActiveSeconds = max(0, microBreakIntervalMinutes * 60 - secs)
            logDebug("微休息推迟 \(minutes) 分钟")
        case .long:
            Stats.shared.longBreakSnoozed()
            activeSeconds = max(0, targetMinutes * 60 - secs)
            logDebug("大休息推迟 \(minutes) 分钟")
        }
        updateStatusIcon()
        syncAppState()
    }

    func snoozeUpcomingBreak(minutes: Int) {
        if let banner = preBreakBanner {
            let kind = banner.kind
            banner.dismiss(animated: true)
            preBreakBanner = nil
            applySnooze(kind: kind, minutes: minutes)
            return
        }
        // 没有预热条时，同时将接近到点的微休/大休顺延 minutes 分钟
        let delta = minutes * 60
        if microBreakEnabled {
            microBreakActiveSeconds = max(0, microBreakActiveSeconds - delta)
            Stats.shared.microBreakSnoozed()
        }
        if longBreakEnabled {
            activeSeconds = max(0, activeSeconds - delta)
            Stats.shared.longBreakSnoozed()
        }
        isReminding = false
        deferredBreak = nil
        hasRecordedCurrentDeferral = false
        logDebug("手动推迟即将到来的休息 \(minutes) 分钟")
        updateStatusIcon()
        syncAppState()
    }

    func setManualDND(minutes: Int?) {
        if let mins = minutes, mins > 0 {
            manualDNDUntil = Date().addingTimeInterval(TimeInterval(mins * 60))
            preBreakBanner?.dismiss(animated: true)
            preBreakBanner = nil
            logDebug("开启手动专注免打扰 \(mins) 分钟")
        } else {
            manualDNDUntil = nil
            logDebug("手动专注免打扰已取消")
        }
        updateStatusIcon()
        syncAppState()
    }

    // MARK: - 调试标志检测

    private func handleDebugFlags() -> Bool {
        let fm = FileManager.default

        if fm.fileExists(atPath: "/tmp/rr_preview_blink.flag") {
            try? fm.removeItem(atPath: "/tmp/rr_preview_blink.flag")
            blinkReminder.fire(manual: true)
        }
        if fm.fileExists(atPath: "/tmp/rr_preview_halo.flag") {
            try? fm.removeItem(atPath: "/tmp/rr_preview_halo.flag")
            blinkReminder.previewHalo()
        }
        if fm.fileExists(atPath: "/tmp/rr_preview_banner.flag") {
            try? fm.removeItem(atPath: "/tmp/rr_preview_banner.flag")
            presentPreBreakBanner(kind: .micro, preview: true)
        }
        if fm.fileExists(atPath: "/tmp/rr_preview_micro.flag") {
            try? fm.removeItem(atPath: "/tmp/rr_preview_micro.flag")
            presentMicroBreakOverlay(isPreview: true)
            return true
        }
        if fm.fileExists(atPath: "/tmp/rr_preview.flag") {
            try? fm.removeItem(atPath: "/tmp/rr_preview.flag")
            presentSleepOverlay(forceSleep: false)
            return true
        }
        if fm.fileExists(atPath: "/tmp/rr_start_longbreak.flag") {
            try? fm.removeItem(atPath: "/tmp/rr_start_longbreak.flag")
            startLongBreakNowAction()
            return true
        }
        if fm.fileExists(atPath: "/tmp/rr_preview_report.flag") {
            try? fm.removeItem(atPath: "/tmp/rr_preview_report.flag")
            openTodayReportAction()
        }
        if fm.fileExists(atPath: "/tmp/rr_preview_popover.flag") {
            try? fm.removeItem(atPath: "/tmp/rr_preview_popover.flag")
            showPopover()
            DispatchQueue.main.asyncAfter(deadline: .now() + 4.0) { [weak self] in
                self?.closePopover()
            }
        }
        if fm.fileExists(atPath: "/tmp/rr_preview_settings.flag") {
            try? fm.removeItem(atPath: "/tmp/rr_preview_settings.flag")
            openSettingsWindow()
        }
        return false
    }

    // MARK: - 微休息全屏指引

    func presentMicroBreakOverlay(isPreview: Bool = false) {
        guard microOverlay == nil else {
            logDebug("presentMicroBreakOverlay: 遮罩已在显示中，忽略本次")
            return
        }
        preBreakBanner?.dismiss(animated: false)
        preBreakBanner = nil
        isInMicroBreak = true
        updateStatusIcon()
        syncAppState()

        if !isPreview && soundEnabled {
            NSSound(named: "Glass")?.play()
        }

        if !isPreview && voiceEnabled {
            DispatchQueue.global(qos: .background).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/say")
                process.arguments = ["请闭眼两秒，完成泪膜重涂"]
                try? process.run()
            }
        }

        let snap = Stats.shared.todaySnapshot
        let ov = MicroBreakOverlay(
            duration: TimeInterval(microBreakDurationSeconds),
            graceSeconds: TimeInterval(microGraceSeconds),
            theme: Style.activeTheme,
            completedCountToday: snap.microCompleted,
            streakCount: snap.consecutiveMicroCompleted
        )
        microOverlay = ov
        ov.onFinish = { [weak self] naturally, snoozedMinutes in
            guard let self = self else { return }
            self.microOverlay = nil
            self.isInMicroBreak = false

            if !isPreview {
                if let mins = snoozedMinutes {
                    Stats.shared.microBreakEnded(naturally: false)
                    self.applySnooze(kind: .micro, minutes: mins)
                } else {
                    self.microBreakActiveSeconds = 0
                    Stats.shared.microBreakEnded(naturally: naturally)
                }
                if naturally {
                    self.blinkReminder.reset(restoreIcon: false)
                }
            }

            self.updateStatusIcon()
            self.syncAppState()
            logDebug("微休息结束 (自然完成=\(naturally), 推迟=\(String(describing: snoozedMinutes)), 预览=\(isPreview))")
        }
        ov.present()
        if !isPreview {
            Stats.shared.microBreakStarted()
        }
        logDebug("触发微休息全屏提醒，时长 \(microBreakDurationSeconds) 秒，宽限期 \(microGraceSeconds) 秒，预览=\(isPreview)")
    }

    // MARK: - 大休息提醒与 4K 呼吸画面

    func triggerReminder() {
        isReminding = true
        Stats.shared.longBreakTriggered()
        updateStatusIcon()
        syncAppState()

        let minutes = targetMinutes
        let message = "您已连续使用 Mac 达到 \(minutes) 分钟，请眺望远方、起身喝水或活动活动身体！"

        let soundClause = soundEnabled ? " sound name \"Glass\"" : ""
        let script = "display notification \"" + message + "\" with title \"休息提醒 ☕️\" subtitle \"关爱眼睛与身体\"" + soundClause
        runAppleScript(script)

        if voiceEnabled {
            let voiceText = "主人，您已经连续工作\(minutes)分钟了，请休息一下眼睛，起来活动活动吧。"
            DispatchQueue.global(qos: .background).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/say")
                process.arguments = [voiceText]
                try? process.run()
            }
        }

        if forceSleepEnabled {
            presentSleepOverlay(forceSleep: true)
        } else if loopVideoEnabled {
            presentSleepOverlay(forceSleep: false, autoRest: true)
        }
    }

    func presentSleepOverlay(forceSleep: Bool, manual: Bool = false, autoRest: Bool = false) {
        guard overlay == nil else {
            logDebug("presentSleepOverlay: 遮罩已在显示中，忽略本次")
            return
        }
        preBreakBanner?.dismiss(animated: false)
        preBreakBanner = nil

        let realRest = manual || autoRest
        let isPreview = !forceSleep && !realRest
        let willUseLoop = loopVideoEnabled && BreakOverlay.isAnyRestVisualAvailable

        let ov = BreakOverlay(
            duration: TimeInterval(sleepLeadSeconds),
            theme: Style.activeTheme,
            pattern: appState.breathingPattern,
            willForceSleepOnly: forceSleep && !willUseLoop,
            preferProcedural: appState.proceduralRendererEnabled,
            showWellnessTip: appState.longBreakTipEnabled
        )
        overlay = ov

        ov.onSnooze = { [weak self] mins in
            guard let self = self else { return }
            self.overlay = nil
            self.isReminding = false
            if !isPreview {
                self.applySnooze(kind: .long, minutes: mins)
            }
            self.updateStatusIcon()
            self.syncAppState()
        }

        ov.onFinish = { [weak self] naturally in
            guard let self = self else { return }

            guard naturally else {
                self.overlay?.dismiss(animated: true)
                self.overlay = nil
                if isPreview {
                    logDebug("预览：用户按 Esc 结束预览（不影响计时）")
                } else {
                    Stats.shared.longBreakSkipped(fromBanner: false)
                    self.skipLongBreak()
                    logDebug("用户按 Esc 取消了大休息引导，本轮记为跳过")
                }
                return
            }

            guard forceSleep else {
                if self.loopVideoEnabled,
                   self.overlay?.enterRestLoop(countdownSeconds: self.restCountdownMinutes * 60) == true {
                    self.inRestLoop = true
                    self.restLoopResumeTicks = 0
                    self.restLoopIsPreview = !realRest
                    if realRest {
                        Stats.shared.longBreakStarted()
                        logDebug(manual ? "立即大休：进入呼吸休息画面" : "到点大休：自动进入呼吸休息画面")
                    } else {
                        logDebug("预览：进入呼吸休息画面（不影响计时）")
                    }
                    self.syncAppState()
                } else if realRest {
                    self.overlay?.dismiss(animated: true)
                    self.overlay = nil
                    self.skipLongBreak()
                    logDebug("大休：休息视觉不可用，引导结束后收尾")
                } else {
                    self.overlay?.dismiss(animated: true)
                    self.overlay = nil
                    logDebug("预览动画播完")
                }
                return
            }

            if self.loopVideoEnabled,
               self.overlay?.enterRestLoop(countdownSeconds: self.restCountdownMinutes * 60) == true {
                self.inRestLoop = true
                self.restLoopResumeTicks = 0
                self.restLoopIsPreview = false
                Stats.shared.longBreakStarted()
                self.syncAppState()
                logDebug("进入呼吸休息画面（伪熄屏）")
            } else {
                Stats.shared.longBreakStarted()
                self.forceDisplaySleep()
                self.pendingResetAfterSleep = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
                    self?.overlay?.dismiss()
                    self?.overlay = nil
                }
            }
        }

        ov.onExitLoop = { [weak self] in
            self?.exitRestLoop()
        }

        ov.present()
        syncAppState()
        logDebug("presentSleepOverlay: forceSleep=\(forceSleep) duration=\(sleepLeadSeconds)s theme=\(Style.activeTheme.displayName)")
    }

    func exitRestLoop() {
        guard inRestLoop else { return }
        inRestLoop = false
        restLoopResumeTicks = 0

        overlay?.dismiss(animated: true)
        overlay = nil

        if restLoopIsPreview {
            restLoopIsPreview = false
            presence = .focusing
            Stats.shared.longBreakEnded(preview: true)
            logDebug("预览的休息画面结束（不影响计时）")
        } else {
            activeSeconds = 0
            microBreakActiveSeconds = 0
            isReminding = false
            deferredBreak = nil
            hasRecordedCurrentDeferral = false
            presence = .focusing
            Stats.shared.longBreakEnded(preview: false)
            blinkReminder.reset(restoreIcon: false)
            logDebug("呼吸休息画面结束，大休息与微休息计时清零")
        }
        updateStatusIcon()
        syncAppState()
    }

    func skipLongBreak() {
        overlay = nil
        inRestLoop = false
        restLoopResumeTicks = 0
        restLoopIsPreview = false
        pendingResetAfterSleep = false
        isReminding = false
        deferredBreak = nil
        hasRecordedCurrentDeferral = false
        activeSeconds = 0
        microBreakActiveSeconds = 0
        presence = .focusing
        blinkReminder.reset(restoreIcon: false)
        updateStatusIcon()
        syncAppState()
    }

    func forceDisplaySleep() {
        logDebug("forceDisplaySleep: 执行 pmset displaysleepnow")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        p.arguments = ["displaysleepnow"]
        do {
            try p.run()
            p.waitUntilExit()
            logDebug("pmset displaysleepnow 退出码 = \(p.terminationStatus)")
        } catch {
            logDebug("forceDisplaySleep 失败: \(error)")
        }
    }

    func runAppleScript(_ script: String) {
        DispatchQueue.global(qos: .userInitiated).async {
            var error: NSDictionary?
            if let appleScript = NSAppleScript(source: script) {
                appleScript.executeAndReturnError(&error)
            }
        }
    }

    // MARK: - 菜单 / 按钮动作

    @objc func startLongBreakNowAction() {
        guard overlay == nil, !inRestLoop else { return }

        if microOverlay != nil {
            microOverlay?.dismiss(animated: true, naturally: false, snoozedMinutes: nil)
        }
        preBreakBanner?.dismiss(animated: false)
        preBreakBanner = nil
        pendingResetAfterSleep = false
        deferredBreak = nil
        hasRecordedCurrentDeferral = false

        isReminding = true
        Stats.shared.longBreakTriggered()
        updateStatusIcon()
        syncAppState()

        presentSleepOverlay(forceSleep: forceSleepEnabled, manual: true)
    }

    @objc func startMicroBreakNowAction() {
        guard microOverlay == nil, overlay == nil, !inRestLoop else { return }
        deferredBreak = nil
        hasRecordedCurrentDeferral = false
        presentMicroBreakOverlay(isPreview: false)
    }

    @objc func snooze5MinutesAction() {
        snoozeUpcomingBreak(minutes: 5)
    }

    @objc func resetTimerAction() {
        activeSeconds = 0
        microBreakActiveSeconds = 0
        isReminding = false
        isInMicroBreak = false
        pendingResetAfterSleep = false
        inRestLoop = false
        deferredBreak = nil
        hasRecordedCurrentDeferral = false
        preBreakBanner?.dismiss(animated: true)
        preBreakBanner = nil
        overlay?.dismiss(animated: true)
        overlay = nil
        microOverlay?.dismiss(animated: true, naturally: false, snoozedMinutes: nil)
        microOverlay = nil
        blinkReminder.reset(restoreIcon: true)
        updateStatusIcon()
        syncAppState()
        logDebug("手动重置所有计时")
    }

    @objc func togglePauseAction() {
        isManualPaused.toggle()
        if isManualPaused {
            preBreakBanner?.dismiss(animated: true)
            preBreakBanner = nil
        }
        updateStatusIcon()
        syncAppState()
    }

    @objc func openSettingsAction() {
        openSettingsWindow()
    }

    @objc func quitAction() {
        NSApplication.shared.terminate(nil)
    }

    private func resetAllPreferences() {
        let store = AppDefaults.store
        let keys = [
            ConfigKeys.targetMinutes, ConfigKeys.longBreakEnabled, ConfigKeys.forceSleepEnabled,
            ConfigKeys.forceSleepLeadSeconds, ConfigKeys.loopVideoEnabled, ConfigKeys.restCountdownMinutes,
            ConfigKeys.microBreakEnabled, ConfigKeys.microBreakIntervalMinutes, ConfigKeys.microBreakDurationSeconds,
            ConfigKeys.microGraceSeconds, ConfigKeys.blinkReminderEnabled, ConfigKeys.blinkIntervalMinutes,
            ConfigKeys.blinkHaloEnabled, ConfigKeys.awayThresholdSeconds, ConfigKeys.preBreakWarningEnabled,
            ConfigKeys.preBreakWarningSeconds, ConfigKeys.smartDNDEnabled, ConfigKeys.smartDNDAvoidCamera,
            ConfigKeys.smartDNDAvoidMic, ConfigKeys.smartDNDAvoidFullscreen, ConfigKeys.themeId,
            ConfigKeys.nightCareEnabled, ConfigKeys.nightCareStartHour, ConfigKeys.nightCareEndHour,
            ConfigKeys.breathingPatternId, ConfigKeys.proceduralRendererEnabled, ConfigKeys.longBreakTipEnabled,
            ConfigKeys.showCountdownInMenuBar, ConfigKeys.soundEnabled, ConfigKeys.voiceEnabled
        ]
        keys.forEach { store.removeObject(forKey: $0) }
        appState.reloadFromStore()
        lastIconState = ""
        updateStatusIcon()
        syncAppState()
        logDebug("已恢复全部默认设置")
    }

    // MARK: - 用眼报告生成

    private func reportDateKey(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    private func pythonInterpreter() -> String {
        let candidates = [
            ProcessInfo.processInfo.environment["RESTREMINDER_PYTHON"],
            "/opt/homebrew/bin/python3",
            "/usr/local/bin/python3",
            "/usr/bin/python3"
        ].compactMap { $0 }
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) } ?? "/usr/bin/python3"
    }

    @objc func openTodayReportAction() {
        Stats.shared.flush(force: true)
        generateAndOpenReport(daysAgo: 0)
    }

    @objc func openYesterdayReportAction() {
        generateAndOpenReport(daysAgo: 1)
    }

    @objc func revealReportsFolderAction() {
        Paths.ensure(Paths.reportsDir)
        NSWorkspace.shared.open(URL(fileURLWithPath: Paths.reportsDir))
    }

    private func generateAndOpenReport(daysAgo: Int) {
        let key = reportDateKey(Calendar.current.date(byAdding: .day, value: -daysAgo, to: Date()) ?? Date())
        let htmlPath = Paths.reportsDir + "/\(key).html"
        let script = Paths.toolsDir + "/daily_report.py"

        Paths.ensure(Paths.reportsDir)

        guard FileManager.default.fileExists(atPath: script) else {
            logDebug("用眼报告失败：找不到脚本 \(script)")
            notifyReportError("缺少生成脚本，请重新运行 install.sh 安装 tools")
            return
        }

        logDebug("开始生成用眼报告 \(key)")

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }

            let process = Process()
            process.executableURL = URL(fileURLWithPath: self.pythonInterpreter())
            process.arguments = [script, "--date", key]
            process.currentDirectoryURL = URL(fileURLWithPath: Paths.toolsDir)

            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe

            var failure: String?
            do {
                try process.run()
                let out = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                if process.terminationStatus != 0 {
                    let text = String(data: out, encoding: .utf8) ?? ""
                    failure = "退出码 \(process.terminationStatus)："
                        + String(text.suffix(200)).trimmingCharacters(in: .whitespacesAndNewlines)
                }
            } catch {
                failure = error.localizedDescription
            }

            DispatchQueue.main.async {
                if let failure = failure {
                    logDebug("用眼报告生成失败：\(failure)")
                    self.notifyReportError(failure)
                    return
                }
                guard FileManager.default.fileExists(atPath: htmlPath) else {
                    logDebug("用眼报告生成失败：脚本未产出 \(htmlPath)")
                    self.notifyReportError("脚本没有产出报告文件")
                    return
                }
                logDebug("用眼报告已打开：\(htmlPath)")
                NSWorkspace.shared.open(URL(fileURLWithPath: htmlPath))
            }
        }
    }

    private func notifyReportError(_ message: String) {
        let safe = message
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: " ")
        runAppleScript("display notification \"\(safe)\" with title \"用眼报告生成失败\"")
    }

    // MARK: - 开机自启（LaunchAgent）

    static let autostartLabel = "com.zephyr777.restreminder"

    var launchAgentPlistURL: URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return home.appendingPathComponent("Library/LaunchAgents/\(AppDelegate.autostartLabel).plist")
    }

    func checkAutostartInstalled() -> Bool {
        return FileManager.default.fileExists(atPath: launchAgentPlistURL.path)
    }

    @discardableResult
    func runLaunchctl(_ args: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        p.arguments = args
        do {
            try p.run()
            p.waitUntilExit()
            return p.terminationStatus
        } catch {
            logDebug("launchctl \(args.joined(separator: " ")) failed: \(error)")
            return -1
        }
    }

    func installAutostart() {
        let programArguments: String
        // 优先与本机已验证稳定的常驻可执行文件路径保持一致（保证状态栏图标稳定落在右上角）
        if FileManager.default.isExecutableFile(atPath: Paths.binExecutable) {
            programArguments = "        <string>\(Paths.binExecutable)</string>"
        } else if Bundle.main.bundleURL.pathExtension == "app" {
            programArguments = """
                    <string>/usr/bin/open</string>
                    <string>-a</string>
                    <string>\(Bundle.main.bundleURL.path)</string>
            """
        } else if let exe = Bundle.main.executableURL {
            programArguments = "        <string>\(exe.path)</string>"
        } else {
            logDebug("installAutostart: 无法确定可执行文件路径")
            return
        }

        let plistContent = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Label</key>
            <string>\(AppDelegate.autostartLabel)</string>
            <key>ProgramArguments</key>
            <array>
        \(programArguments)
            </array>
            <key>RunAtLoad</key>
            <true/>
            <key>KeepAlive</key>
            <false/>
        </dict>
        </plist>
        """

        let launchAgentsDir = launchAgentPlistURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: launchAgentsDir, withIntermediateDirectories: true)
        try? plistContent.write(to: launchAgentPlistURL, atomically: true, encoding: .utf8)

        runLaunchctl(["bootout", "gui/\(getuid())/\(AppDelegate.autostartLabel)"])
        let code = runLaunchctl(["bootstrap", "gui/\(getuid())", launchAgentPlistURL.path])
        logDebug("installAutostart: bootstrap exit=\(code) plist=\(launchAgentPlistURL.path)")
    }

    func uninstallAutostart() {
        runLaunchctl(["bootout", "gui/\(getuid())/\(AppDelegate.autostartLabel)"])
        try? FileManager.default.removeItem(at: launchAgentPlistURL)
    }
}
