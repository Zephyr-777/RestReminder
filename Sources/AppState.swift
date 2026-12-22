import Cocoa
import SwiftUI

enum SettingsSection: String, CaseIterable, Identifiable {
    case rhythm = "休息节律"
    case smartDND = "防打扰与提醒"
    case visual = "视觉与呼吸"
    case reports = "报告与数据"
    case general = "通用"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .rhythm:   return "timer"
        case .smartDND: return "moon.stars.fill"
        case .visual:   return "sparkles"
        case .reports:  return "chart.bar.xaxis"
        case .general:  return "gearshape.fill"
        }
    }
}

// MARK: - 全局响应式状态中心（AppDelegate ↔ SwiftUI Popover & Settings）

final class AppState: ObservableObject {

    // MARK: 设置页当前选中的侧栏分区
    @Published var selectedSettingsSection: SettingsSection = .rhythm

    // MARK: 实时运行态
    @Published var presence: Presence = .focusing
    @Published var isManualPaused: Bool = false
    @Published var manualDNDUntil: Date? = nil
    @Published var smartContext: SmartContextSnapshot = SmartContextSnapshot()
    @Published var activeDNDReason: SmartDNDReason? = nil
    @Published var deferredBreakKind: PreBreakKind? = nil

    @Published var isReminding: Bool = false
    @Published var isInMicroBreak: Bool = false
    @Published var inRestLoop: Bool = false
    @Published var isPreBreakBannerShowing: Bool = false

    @Published var microActiveSeconds: Int = 0
    @Published var longActiveSeconds: Int = 0
    @Published var blinkSecondsLeft: Int = 300
    @Published var blinkProgress: Double = 0.0

    @Published var lastIdleSeconds: Int = 0
    @Published var mediaPlaying: Bool = false
    @Published var displayAsleep: Bool = false

    @Published var today: TodaySnapshot = TodaySnapshot()
    @Published var isNightCareActive: Bool = Style.isNightCareActiveNow
    @Published var activeTheme: RestTheme = Style.activeTheme

    // MARK: 设置项（双向绑定，改动即刻持久化并通知引擎）

    @Published var microBreakEnabled: Bool {
        didSet { persistAndNotify(ConfigKeys.microBreakEnabled, microBreakEnabled) }
    }
    @Published var microBreakIntervalMinutes: Int {
        didSet { persistAndNotify(ConfigKeys.microBreakIntervalMinutes, microBreakIntervalMinutes) }
    }
    @Published var microBreakDurationSeconds: Int {
        didSet { persistAndNotify(ConfigKeys.microBreakDurationSeconds, microBreakDurationSeconds) }
    }
    @Published var microGraceSeconds: Int {
        didSet { persistAndNotify(ConfigKeys.microGraceSeconds, microGraceSeconds) }
    }

    @Published var longBreakEnabled: Bool {
        didSet { persistAndNotify(ConfigKeys.longBreakEnabled, longBreakEnabled) }
    }
    @Published var targetMinutes: Int {
        didSet { persistAndNotify(ConfigKeys.targetMinutes, targetMinutes) }
    }
    @Published var restCountdownMinutes: Int {
        didSet { persistAndNotify(ConfigKeys.restCountdownMinutes, restCountdownMinutes) }
    }
    @Published var sleepLeadSeconds: Int {
        didSet { persistAndNotify(ConfigKeys.forceSleepLeadSeconds, sleepLeadSeconds) }
    }
    @Published var forceSleepEnabled: Bool {
        didSet { persistAndNotify(ConfigKeys.forceSleepEnabled, forceSleepEnabled) }
    }
    @Published var loopVideoEnabled: Bool {
        didSet { persistAndNotify(ConfigKeys.loopVideoEnabled, loopVideoEnabled) }
    }

    @Published var blinkEnabled: Bool {
        didSet { persistAndNotify(ConfigKeys.blinkReminderEnabled, blinkEnabled) }
    }
    @Published var blinkIntervalMinutes: Int {
        didSet { persistAndNotify(ConfigKeys.blinkIntervalMinutes, blinkIntervalMinutes) }
    }
    @Published var blinkHaloEnabled: Bool {
        didSet { persistAndNotify(ConfigKeys.blinkHaloEnabled, blinkHaloEnabled) }
    }

    @Published var preBreakWarningEnabled: Bool {
        didSet { persistAndNotify(ConfigKeys.preBreakWarningEnabled, preBreakWarningEnabled) }
    }
    @Published var preBreakWarningSeconds: Int {
        didSet { persistAndNotify(ConfigKeys.preBreakWarningSeconds, preBreakWarningSeconds) }
    }

    @Published var smartDNDEnabled: Bool {
        didSet { persistAndNotify(ConfigKeys.smartDNDEnabled, smartDNDEnabled) }
    }
    @Published var smartDNDAvoidCamera: Bool {
        didSet { persistAndNotify(ConfigKeys.smartDNDAvoidCamera, smartDNDAvoidCamera) }
    }
    @Published var smartDNDAvoidMic: Bool {
        didSet { persistAndNotify(ConfigKeys.smartDNDAvoidMic, smartDNDAvoidMic) }
    }
    @Published var smartDNDAvoidFullscreen: Bool {
        didSet { persistAndNotify(ConfigKeys.smartDNDAvoidFullscreen, smartDNDAvoidFullscreen) }
    }
    @Published var awayThresholdMinutes: Int {
        didSet { persistAndNotify(ConfigKeys.awayThresholdSeconds, awayThresholdMinutes * 60) }
    }

    @Published var selectedTheme: RestTheme {
        didSet {
            persistAndNotify(ConfigKeys.themeId, selectedTheme.rawValue)
            refreshThemeDerived()
        }
    }
    @Published var nightCareEnabled: Bool {
        didSet {
            persistAndNotify(ConfigKeys.nightCareEnabled, nightCareEnabled)
            refreshThemeDerived()
        }
    }
    @Published var nightCareStartHour: Int {
        didSet {
            persistAndNotify(ConfigKeys.nightCareStartHour, nightCareStartHour)
            refreshThemeDerived()
        }
    }
    @Published var nightCareEndHour: Int {
        didSet {
            persistAndNotify(ConfigKeys.nightCareEndHour, nightCareEndHour)
            refreshThemeDerived()
        }
    }
    @Published var breathingPattern: BreathingPattern {
        didSet { persistAndNotify(ConfigKeys.breathingPatternId, breathingPattern.rawValue) }
    }
    @Published var proceduralRendererEnabled: Bool {
        didSet { persistAndNotify(ConfigKeys.proceduralRendererEnabled, proceduralRendererEnabled) }
    }
    @Published var longBreakTipEnabled: Bool {
        didSet { persistAndNotify(ConfigKeys.longBreakTipEnabled, longBreakTipEnabled) }
    }
    @Published var showCountdownInMenuBar: Bool {
        didSet { persistAndNotify(ConfigKeys.showCountdownInMenuBar, showCountdownInMenuBar) }
    }

    @Published var soundEnabled: Bool {
        didSet { persistAndNotify(ConfigKeys.soundEnabled, soundEnabled) }
    }
    @Published var voiceEnabled: Bool {
        didSet { persistAndNotify(ConfigKeys.voiceEnabled, voiceEnabled) }
    }
    @Published var autostartEnabled: Bool = false

    private var isBootstrapping = true

    // MARK: 回调钩子（由 AppDelegate 注入）
    var onSettingsChanged: (() -> Void)?
    var onStartLongBreak: (() -> Void)?
    var onStartMicroBreak: (() -> Void)?
    var onSnoozeNextBreak: ((Int) -> Void)?
    var onResetTimers: (() -> Void)?
    var onTogglePause: (() -> Void)?
    var onSetManualDND: ((Int?) -> Void)?
    var onPreviewMicro: (() -> Void)?
    var onPreviewLong: (() -> Void)?
    var onPreviewBlink: (() -> Void)?
    var onPreviewBanner: (() -> Void)?
    var onOpenTodayReport: (() -> Void)?
    var onOpenYesterdayReport: (() -> Void)?
    var onRevealReportsFolder: (() -> Void)?
    var onRevealDataFolder: (() -> Void)?
    var onOpenSettings: (() -> Void)?
    var onOpenLogs: (() -> Void)?
    var onToggleAutostart: ((Bool) -> Void)?
    var onResetDefaults: (() -> Void)?
    var onQuit: (() -> Void)?

    init() {
        let d = AppDefaults.store
        func boolVal(_ key: String, _ def: Bool) -> Bool {
            d.object(forKey: key) == nil ? def : d.bool(forKey: key)
        }
        func intVal(_ key: String, _ def: Int) -> Int {
            d.object(forKey: key) == nil ? def : d.integer(forKey: key)
        }

        microBreakEnabled = boolVal(ConfigKeys.microBreakEnabled, true)
        microBreakIntervalMinutes = max(5, intVal(ConfigKeys.microBreakIntervalMinutes, 15))
        microBreakDurationSeconds = max(5, intVal(ConfigKeys.microBreakDurationSeconds, 15))
        microGraceSeconds = max(0, intVal(ConfigKeys.microGraceSeconds, 2))

        longBreakEnabled = boolVal(ConfigKeys.longBreakEnabled, true)
        targetMinutes = max(15, intVal(ConfigKeys.targetMinutes, 45))
        restCountdownMinutes = max(0, intVal(ConfigKeys.restCountdownMinutes, 5))
        sleepLeadSeconds = max(3, intVal(ConfigKeys.forceSleepLeadSeconds, 8))
        forceSleepEnabled = boolVal(ConfigKeys.forceSleepEnabled, false)
        loopVideoEnabled = boolVal(ConfigKeys.loopVideoEnabled, true)

        blinkEnabled = boolVal(ConfigKeys.blinkReminderEnabled, true)
        blinkIntervalMinutes = max(1, intVal(ConfigKeys.blinkIntervalMinutes, 5))
        blinkHaloEnabled = boolVal(ConfigKeys.blinkHaloEnabled, false)

        preBreakWarningEnabled = boolVal(ConfigKeys.preBreakWarningEnabled, true)
        preBreakWarningSeconds = max(5, intVal(ConfigKeys.preBreakWarningSeconds, 15))

        smartDNDEnabled = boolVal(ConfigKeys.smartDNDEnabled, true)
        smartDNDAvoidCamera = boolVal(ConfigKeys.smartDNDAvoidCamera, true)
        smartDNDAvoidMic = boolVal(ConfigKeys.smartDNDAvoidMic, true)
        smartDNDAvoidFullscreen = boolVal(ConfigKeys.smartDNDAvoidFullscreen, true)
        awayThresholdMinutes = max(1, intVal(ConfigKeys.awayThresholdSeconds, 300) / 60)

        selectedTheme = Style.selectedTheme
        nightCareEnabled = Style.nightCareEnabled
        nightCareStartHour = Style.nightCareStartHour
        nightCareEndHour = Style.nightCareEndHour
        breathingPattern = Style.selectedBreathingPattern
        proceduralRendererEnabled = boolVal(ConfigKeys.proceduralRendererEnabled, true)
        longBreakTipEnabled = boolVal(ConfigKeys.longBreakTipEnabled, true)
        showCountdownInMenuBar = boolVal(ConfigKeys.showCountdownInMenuBar, false)

        soundEnabled = boolVal(ConfigKeys.soundEnabled, true)
        voiceEnabled = boolVal(ConfigKeys.voiceEnabled, true)

        isBootstrapping = false
        refreshThemeDerived()
    }

    private func persistAndNotify(_ key: String, _ value: Any) {
        guard !isBootstrapping else { return }
        AppDefaults.store.set(value, forKey: key)
        onSettingsChanged?()
    }

    func refreshThemeDerived() {
        isNightCareActive = Style.isNightCareActiveNow
        activeTheme = Style.activeTheme
    }

    func reloadFromStore() {
        isBootstrapping = true
        let d = AppDefaults.store
        func boolVal(_ key: String, _ def: Bool) -> Bool {
            d.object(forKey: key) == nil ? def : d.bool(forKey: key)
        }
        func intVal(_ key: String, _ def: Int) -> Int {
            d.object(forKey: key) == nil ? def : d.integer(forKey: key)
        }

        microBreakEnabled = boolVal(ConfigKeys.microBreakEnabled, true)
        microBreakIntervalMinutes = max(5, intVal(ConfigKeys.microBreakIntervalMinutes, 15))
        microBreakDurationSeconds = max(5, intVal(ConfigKeys.microBreakDurationSeconds, 15))
        microGraceSeconds = max(0, intVal(ConfigKeys.microGraceSeconds, 2))
        longBreakEnabled = boolVal(ConfigKeys.longBreakEnabled, true)
        targetMinutes = max(15, intVal(ConfigKeys.targetMinutes, 45))
        restCountdownMinutes = max(0, intVal(ConfigKeys.restCountdownMinutes, 5))
        sleepLeadSeconds = max(3, intVal(ConfigKeys.forceSleepLeadSeconds, 8))
        forceSleepEnabled = boolVal(ConfigKeys.forceSleepEnabled, false)
        loopVideoEnabled = boolVal(ConfigKeys.loopVideoEnabled, true)
        blinkEnabled = boolVal(ConfigKeys.blinkReminderEnabled, true)
        blinkIntervalMinutes = max(1, intVal(ConfigKeys.blinkIntervalMinutes, 5))
        blinkHaloEnabled = boolVal(ConfigKeys.blinkHaloEnabled, false)
        preBreakWarningEnabled = boolVal(ConfigKeys.preBreakWarningEnabled, true)
        preBreakWarningSeconds = max(5, intVal(ConfigKeys.preBreakWarningSeconds, 15))
        smartDNDEnabled = boolVal(ConfigKeys.smartDNDEnabled, true)
        smartDNDAvoidCamera = boolVal(ConfigKeys.smartDNDAvoidCamera, true)
        smartDNDAvoidMic = boolVal(ConfigKeys.smartDNDAvoidMic, true)
        smartDNDAvoidFullscreen = boolVal(ConfigKeys.smartDNDAvoidFullscreen, true)
        awayThresholdMinutes = max(1, intVal(ConfigKeys.awayThresholdSeconds, 300) / 60)
        selectedTheme = Style.selectedTheme
        nightCareEnabled = Style.nightCareEnabled
        nightCareStartHour = Style.nightCareStartHour
        nightCareEndHour = Style.nightCareEndHour
        breathingPattern = Style.selectedBreathingPattern
        proceduralRendererEnabled = boolVal(ConfigKeys.proceduralRendererEnabled, true)
        longBreakTipEnabled = boolVal(ConfigKeys.longBreakTipEnabled, true)
        showCountdownInMenuBar = boolVal(ConfigKeys.showCountdownInMenuBar, false)
        soundEnabled = boolVal(ConfigKeys.soundEnabled, true)
        voiceEnabled = boolVal(ConfigKeys.voiceEnabled, true)
        isBootstrapping = false
        refreshThemeDerived()
    }

    // MARK: 派生展示值

    var microTotalSeconds: Int { microBreakIntervalMinutes * 60 }
    var longTotalSeconds: Int { targetMinutes * 60 }

    var microRemainingSeconds: Int {
        max(0, microTotalSeconds - microActiveSeconds)
    }

    var longRemainingSeconds: Int {
        max(0, longTotalSeconds - longActiveSeconds)
    }

    var microProgress: Double {
        guard microTotalSeconds > 0 else { return 0 }
        return min(1.0, max(0.0, Double(microActiveSeconds) / Double(microTotalSeconds)))
    }

    var longProgress: Double {
        guard longTotalSeconds > 0 else { return 0 }
        return min(1.0, max(0.0, Double(longActiveSeconds) / Double(longTotalSeconds)))
    }

    var manualDNDRemainingText: String? {
        guard let until = manualDNDUntil else { return nil }
        let rem = Int(ceil(until.timeIntervalSinceNow))
        if rem <= 0 { return nil }
        return String(format: "%d:%02d", rem / 60, rem % 60)
    }

    var statusBadgeTitle: String {
        if isInMicroBreak { return "微休息中" }
        if inRestLoop { return "深度呼吸休息中" }
        if isReminding { return "大休息已到点" }
        if isManualPaused { return "已手动暂停" }
        if let rem = manualDNDRemainingText { return "专注免打扰 · 剩 \(rem)" }
        if let dnd = activeDNDReason { return dnd.shortBadge }
        switch presence {
        case .focusing: return "护眼专注计时中"
        case .watching: return "媒体播放中 · 仍计时"
        case .away(let reason): return "\(reason.rawValue) · 已暂停"
        }
    }

    var statusDotColor: Color {
        if isInMicroBreak || inRestLoop { return activeTheme.accent.swiftUIColor }
        if isReminding { return .orange }
        if isManualPaused || activeDNDReason != nil || manualDNDRemainingText != nil { return .yellow }
        switch presence {
        case .focusing: return Color(red: 0.22, green: 0.78, blue: 0.52)
        case .watching: return Color(red: 0.32, green: 0.62, blue: 0.98)
        case .away:     return .gray
        }
    }

    var canStartBreakNow: Bool {
        !inRestLoop && !isInMicroBreak
    }
}

// MARK: - 格式化辅助

enum TimeFormatters {
    static func mmss(_ seconds: Int) -> String {
        let s = max(0, seconds)
        return String(format: "%02d:%02d", s / 60, s % 60)
    }

    static func humanDuration(_ seconds: Int) -> String {
        let s = max(0, seconds)
        if s < 60 { return "\(s)秒" }
        let m = s / 60
        let h = m / 60
        let rm = m % 60
        if h == 0 { return "\(m)分" }
        if rm == 0 { return "\(h)小时" }
        return "\(h)h \(rm)m"
    }
}
