import Cocoa
import SwiftUI

// MARK: - 统一偏好存储
//
// 解决「裸二进制跑在 RestReminder 域，.app 跑在 com.zephyr777.restreminder 域」
// 导致的配置分裂问题：无论以哪种方式启动，一律读写同一个显式 suite。

enum AppDefaults {
    static let suiteIdentifier = "com.zephyr777.restreminder"

    static let store: UserDefaults = {
        let suite = UserDefaults(suiteName: suiteIdentifier) ?? UserDefaults.standard
        migrateFromLegacyStandardIfNeeded(into: suite)
        return suite
    }()

    /// 将早期裸二进制写入 UserDefaults.standard 的偏好合并到统一 suite（只做一次）。
    private static func migrateFromLegacyStandardIfNeeded(into suite: UserDefaults) {
        let flagKey = "_rr_migrated_suite_v2"
        guard !suite.bool(forKey: flagKey) else { return }

        let std = UserDefaults.standard
        let keysToCarry = [
            ConfigKeys.targetMinutes,
            ConfigKeys.soundEnabled,
            ConfigKeys.voiceEnabled,
            ConfigKeys.forceSleepEnabled,
            ConfigKeys.forceSleepLeadSeconds,
            ConfigKeys.awayThresholdSeconds,
            ConfigKeys.loopVideoEnabled,
            ConfigKeys.restCountdownMinutes,
            ConfigKeys.dismissFadeSeconds,
            ConfigKeys.microBreakEnabled,
            ConfigKeys.microBreakIntervalMinutes,
            ConfigKeys.microBreakDurationSeconds,
            ConfigKeys.longBreakEnabled,
            ConfigKeys.blinkReminderEnabled,
            ConfigKeys.blinkIntervalMinutes,
            ConfigKeys.blinkHaloEnabled,
        ]
        for key in keysToCarry {
            if suite.object(forKey: key) == nil, let val = std.object(forKey: key) {
                suite.set(val, forKey: key)
            }
        }
        suite.set(true, forKey: flagKey)
    }
}

// MARK: - 配置键

struct ConfigKeys {
    // 大休息
    static let targetMinutes = "targetMinutes"
    static let longBreakEnabled = "longBreakEnabled"
    static let forceSleepEnabled = "forceSleepEnabled"
    static let forceSleepLeadSeconds = "forceSleepLeadSeconds"
    static let loopVideoEnabled = "loopVideoEnabled"
    static let restCountdownMinutes = "restCountdownMinutes"
    static let dismissFadeSeconds = "dismissFadeSeconds"

    // 微休息
    static let microBreakEnabled = "microBreakEnabled"
    static let microBreakIntervalMinutes = "microBreakIntervalMinutes"
    static let microBreakDurationSeconds = "microBreakDurationSeconds"
    static let microGraceSeconds = "microGraceSeconds"

    // 眨眼节律
    static let blinkReminderEnabled = "blinkReminderEnabled"
    static let blinkIntervalMinutes = "blinkIntervalMinutes"
    static let blinkHaloEnabled = "blinkHaloEnabled"

    // 在场 & 智能防打扰
    static let awayThresholdSeconds = "awayThresholdSeconds"
    static let preBreakWarningEnabled = "preBreakWarningEnabled"
    static let preBreakWarningSeconds = "preBreakWarningSeconds"
    static let smartDNDEnabled = "smartDNDEnabled"
    static let smartDNDAvoidCamera = "smartDNDAvoidCamera"
    static let smartDNDAvoidMic = "smartDNDAvoidMic"
    static let smartDNDAvoidFullscreen = "smartDNDAvoidFullscreen"

    // 视觉主题 & 呼吸引擎 & 深夜护眼
    static let themeId = "themeId"
    static let nightCareEnabled = "nightCareEnabled"
    static let nightCareStartHour = "nightCareStartHour"
    static let nightCareEndHour = "nightCareEndHour"
    static let breathingPatternId = "breathingPatternId"
    static let proceduralRendererEnabled = "proceduralRendererEnabled"
    static let longBreakTipEnabled = "longBreakTipEnabled"
    static let showCountdownInMenuBar = "showCountdownInMenuBar"

    // 通用提醒
    static let soundEnabled = "soundEnabled"
    static let voiceEnabled = "voiceEnabled"
    static let autostartEnabled = "autostartEnabled"
}

// MARK: - 设置项属性包装器

@propertyWrapper
struct BoolSetting {
    let key: String
    let defaultValue: Bool

    init(_ key: String, default defaultValue: Bool) {
        self.key = key
        self.defaultValue = defaultValue
    }

    var wrappedValue: Bool {
        get {
            if AppDefaults.store.object(forKey: key) == nil { return defaultValue }
            return AppDefaults.store.bool(forKey: key)
        }
        nonmutating set { AppDefaults.store.set(newValue, forKey: key) }
    }
}

@propertyWrapper
struct IntSetting {
    let key: String
    let defaultValue: Int

    init(_ key: String, default defaultValue: Int) {
        self.key = key
        self.defaultValue = defaultValue
    }

    var wrappedValue: Int {
        get {
            if AppDefaults.store.object(forKey: key) == nil { return defaultValue }
            return AppDefaults.store.integer(forKey: key)
        }
        nonmutating set { AppDefaults.store.set(newValue, forKey: key) }
    }
}

@propertyWrapper
struct DoubleSetting {
    let key: String
    let defaultValue: Double

    init(_ key: String, default defaultValue: Double) {
        self.key = key
        self.defaultValue = defaultValue
    }

    var wrappedValue: Double {
        get {
            if AppDefaults.store.object(forKey: key) == nil { return defaultValue }
            return AppDefaults.store.double(forKey: key)
        }
        nonmutating set { AppDefaults.store.set(newValue, forKey: key) }
    }
}

@propertyWrapper
struct StringSetting {
    let key: String
    let defaultValue: String

    init(_ key: String, default defaultValue: String) {
        self.key = key
        self.defaultValue = defaultValue
    }

    var wrappedValue: String {
        get {
            AppDefaults.store.string(forKey: key) ?? defaultValue
        }
        nonmutating set { AppDefaults.store.set(newValue, forKey: key) }
    }
}

// MARK: - 护眼视觉主题

struct RGBColor {
    let r: CGFloat
    let g: CGFloat
    let b: CGFloat

    var nsColor: NSColor {
        NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0)
    }

    func nsColor(alpha: CGFloat) -> NSColor {
        NSColor(srgbRed: r, green: g, blue: b, alpha: alpha)
    }

    var swiftUIColor: Color {
        Color(.sRGB, red: Double(r), green: Double(g), blue: Double(b), opacity: 1.0)
    }

    var simd3: SIMD3<Float> {
        SIMD3<Float>(Float(r), Float(g), Float(b))
    }
}

enum RestTheme: String, CaseIterable, Identifiable {
    case auroraTeal = "aurora_teal"
    case forestMist = "forest_mist"
    case amberNight = "amber_night"
    case twilightIndigo = "twilight_indigo"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .auroraTeal: return "极光青"
        case .forestMist: return "林间苔绿"
        case .amberNight: return "琥珀暖夜"
        case .twilightIndigo: return "暮色星蓝"
        }
    }

    var tagline: String {
        switch self {
        case .auroraTeal: return "经典冷青 · 清透平静"
        case .forestMist: return "自然松绿 · 舒缓睫状肌"
        case .amberNight: return "低蓝光暖琥珀 · 深夜护眼"
        case .twilightIndigo: return "深空静谧 · 沉浸放空"
        }
    }

    var bgInner: RGBColor {
        switch self {
        case .auroraTeal:     return RGBColor(r: 0.078, g: 0.086, b: 0.118)  // #14161E
        case .forestMist:     return RGBColor(r: 0.062, g: 0.110, b: 0.086)  // #101C16
        case .amberNight:     return RGBColor(r: 0.118, g: 0.082, b: 0.052)  // #1E150D
        case .twilightIndigo: return RGBColor(r: 0.074, g: 0.090, b: 0.165)  // #13172A
        }
    }

    var bgOuter: RGBColor {
        switch self {
        case .auroraTeal:     return RGBColor(r: 0.014, g: 0.016, b: 0.028)  // #040407
        case .forestMist:     return RGBColor(r: 0.016, g: 0.032, b: 0.024)  // #040806
        case .amberNight:     return RGBColor(r: 0.032, g: 0.020, b: 0.012)  // #080503
        case .twilightIndigo: return RGBColor(r: 0.016, g: 0.020, b: 0.048)  // #04050C
        }
    }

    var accent: RGBColor {
        switch self {
        case .auroraTeal:     return RGBColor(r: 0.42, g: 0.88, b: 0.80)     // #6BE0CC
        case .forestMist:     return RGBColor(r: 0.48, g: 0.86, b: 0.62)     // #7ADB9E
        case .amberNight:     return RGBColor(r: 0.95, g: 0.72, b: 0.45)     // #F2B873
        case .twilightIndigo: return RGBColor(r: 0.56, g: 0.68, b: 1.00)     // #8FADFF
        }
    }

    var secondaryAccent: RGBColor {
        switch self {
        case .auroraTeal:     return RGBColor(r: 0.30, g: 0.66, b: 0.94)
        case .forestMist:     return RGBColor(r: 0.36, g: 0.78, b: 0.74)
        case .amberNight:     return RGBColor(r: 0.88, g: 0.48, b: 0.36)
        case .twilightIndigo: return RGBColor(r: 0.72, g: 0.54, b: 0.98)
        }
    }

    var titleColor: RGBColor {
        switch self {
        case .amberNight:     return RGBColor(r: 0.99, g: 0.95, b: 0.89)
        default:              return RGBColor(r: 0.97, g: 0.98, b: 1.00)
        }
    }

    var subtitleColor: RGBColor {
        switch self {
        case .amberNight:     return RGBColor(r: 0.76, g: 0.67, b: 0.58)
        default:              return RGBColor(r: 0.63, g: 0.67, b: 0.74)
        }
    }
}

// MARK: - 呼吸引导节律

struct BreathSample {
    let expansion: Double       // 0.0 = 静息呼尽，1.0 = 吸满绽放
    let phaseTitle: String      // 慢慢吸气 / 轻柔屏息 / 缓缓呼出 / 自然停顿
    let phaseSecondsLeft: Int   // 当前阶段剩余秒数
    let phaseProgress: Double   // 当前阶段进度 0..1
    let cycleDuration: Double   // 完整呼吸周期（秒）
}

enum BreathingPattern: String, CaseIterable, Identifiable {
    case resonant = "resonant"
    case box = "box"
    case relax478 = "relax_478"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .resonant: return "5.5s 共振呼吸"
        case .box:      return "4-4-4-4 盒式呼吸"
        case .relax478: return "4-7-8 舒缓呼吸"
        }
    }

    var subtitle: String {
        switch self {
        case .resonant: return "吸 5.5s · 呼 5.5s · 稳定心率与眼压"
        case .box:      return "吸 4s · 屏 4s · 呼 4s · 停 4s · 专注减压"
        case .relax478: return "吸 4s · 屏 7s · 呼 8s · 深度放松助眠"
        }
    }

    private var segments: [(title: String, duration: Double, kind: Int)] {
        // kind: 0 = inhale (0->1), 1 = holdFull (1), 2 = exhale (1->0), 3 = holdEmpty (0)
        switch self {
        case .resonant:
            return [("慢慢吸气", 5.5, 0), ("缓缓呼出", 5.5, 2)]
        case .box:
            return [("慢慢吸气", 4.0, 0), ("轻柔屏息", 4.0, 1), ("缓缓呼出", 4.0, 2), ("自然停顿", 4.0, 3)]
        case .relax478:
            return [("慢慢吸气", 4.0, 0), ("轻柔屏息", 7.0, 1), ("缓缓呼出", 8.0, 2)]
        }
    }

    var cycleDuration: Double {
        segments.reduce(0) { $0 + $1.duration }
    }

    func evaluate(at elapsed: TimeInterval) -> BreathSample {
        let total = cycleDuration
        let t = elapsed.truncatingRemainder(dividingBy: total)
        let pos = t < 0 ? t + total : t

        var cursor = 0.0
        for seg in segments {
            let end = cursor + seg.duration
            if pos < end || seg.title == segments.last?.title {
                let local = max(0, min(seg.duration, pos - cursor))
                let p = seg.duration > 0 ? local / seg.duration : 1.0
                let smooth = 0.5 - 0.5 * cos(Double.pi * p)
                let exp: Double
                switch seg.kind {
                case 0: exp = smooth
                case 1: exp = 1.0 - 0.025 * sin(Double.pi * p)
                case 2: exp = 1.0 - smooth
                default: exp = 0.025 * sin(Double.pi * p)
                }
                let left = max(1, Int(ceil(seg.duration - local)))
                return BreathSample(
                    expansion: exp,
                    phaseTitle: seg.title,
                    phaseSecondsLeft: left,
                    phaseProgress: p,
                    cycleDuration: total
                )
            }
            cursor = end
        }
        return BreathSample(expansion: 0, phaseTitle: "慢慢呼吸", phaseSecondsLeft: 1, phaseProgress: 0, cycleDuration: total)
    }
}

// MARK: - 全局视觉样式解析（支持深夜自动切低蓝光琥珀主题）

enum Style {
    static let glowCenterFromTop: CGFloat = 0.415

    enum Background {
        static let centerY: CGFloat = 0.52
    }

    static var selectedTheme: RestTheme {
        let id = AppDefaults.store.string(forKey: ConfigKeys.themeId) ?? RestTheme.auroraTeal.rawValue
        return RestTheme(rawValue: id) ?? .auroraTeal
    }

    static var selectedBreathingPattern: BreathingPattern {
        let id = AppDefaults.store.string(forKey: ConfigKeys.breathingPatternId) ?? BreathingPattern.resonant.rawValue
        return BreathingPattern(rawValue: id) ?? .resonant
    }

    static var nightCareEnabled: Bool {
        if AppDefaults.store.object(forKey: ConfigKeys.nightCareEnabled) == nil { return true }
        return AppDefaults.store.bool(forKey: ConfigKeys.nightCareEnabled)
    }

    static var nightCareStartHour: Int {
        if AppDefaults.store.object(forKey: ConfigKeys.nightCareStartHour) == nil { return 22 }
        return AppDefaults.store.integer(forKey: ConfigKeys.nightCareStartHour)
    }

    static var nightCareEndHour: Int {
        if AppDefaults.store.object(forKey: ConfigKeys.nightCareEndHour) == nil { return 6 }
        return AppDefaults.store.integer(forKey: ConfigKeys.nightCareEndHour)
    }

    static func isNightHour(_ date: Date = Date()) -> Bool {
        let hour = Calendar.current.component(.hour, from: date)
        let start = nightCareStartHour
        let end = nightCareEndHour
        if start == end { return false }
        if start > end {
            return hour >= start || hour < end
        } else {
            return hour >= start && hour < end
        }
    }

    static var isNightCareActiveNow: Bool {
        nightCareEnabled && isNightHour()
    }

    /// 当前时刻生效的主题：开启深夜护眼且处于深夜时段时，自动切为低蓝光琥珀暖夜。
    static var activeTheme: RestTheme {
        isNightCareActiveNow ? .amberNight : selectedTheme
    }
}

// MARK: - 护眼与体态小贴士

enum WellnessTips {
    private static let daytimeTips: [String] = [
        "起身走动两分钟，喝口温水，让肩颈离开固定姿态",
        "看向窗外 6 米以外的远处，让持续紧绷的睫状肌松开",
        "轻轻转动双肩向后绕 5 圈，打开胸廓深呼吸三次",
        "闭眼静静停留片刻，让完整脂质层重新覆盖干燥的眼表",
        "双脚落地站直伸展一下腰背，比一直坐着恢复得更快",
        "离开屏幕这几分钟也别刷手机——近距离看小字同样耗眼"
    ]

    private static let nightTips: [String] = [
        "夜深了，调低一点屏幕亮度，别在全黑环境里只开着高亮屏幕",
        "深夜用眼眨眼率更低，多做几次完整的轻闭眼再睁开",
        "喝一口温水，如果今天的工作可以收尾，早点让眼睛入睡",
        "深夜蓝光会抑制褪黑素，此刻暖色光晕伴你慢呼吸几分钟"
    ]

    static func randomTip(nightMode: Bool = Style.isNightCareActiveNow) -> String {
        let pool = nightMode ? nightTips : daytimeTips
        return pool.randomElement() ?? daytimeTips[0]
    }
}
