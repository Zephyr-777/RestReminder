import Foundation

// MARK: - 每日用眼统计 v2
//
// 埋点原则：只在「真实发生」的位置记一笔，不做事后推测。
// 落盘：~/Library/Application Support/RestReminder/stats/yyyy-MM-dd.json
//
// v2 关键修复与扩展：
//   1. 完全向下兼容全部 43 天历史 v1 JSON 文件（新增字段均 decodeIfPresent 默认 0）。
//   2. 修复「longestSessionSeconds 恒被微休息卡在 15 分钟」的口径 Bug：
//      不再在弹窗瞬间切断连续会话，只有真正完成了有效休息（微休自然完成或停留 ≥8s、
//      大休 ≥30s、或连续离开 ≥60s / 熄屏锁屏）才重置 currentSessionSeconds。
//   3. 新增：推迟次数、早退跳过次数、智能免打扰避让次数、眨眼节律次数、深夜用眼精确秒数。
//   4. 提供只读 TodaySnapshot 给 SwiftUI 面板实时展示，无需频繁读盘。

struct TodaySnapshot: Equatable {
    var screenSeconds: Int = 0
    var awaySeconds: Int = 0
    var pausedSeconds: Int = 0
    var nightScreenSeconds: Int = 0

    var microTriggered: Int = 0
    var microCompleted: Int = 0
    var microSnoozed: Int = 0
    var microSkippedEarly: Int = 0
    var microRestSeconds: Int = 0

    var longTriggered: Int = 0
    var longCompleted: Int = 0
    var longSnoozed: Int = 0
    var longSkipped: Int = 0
    var longRestSeconds: Int = 0

    var blinkCount: Int = 0
    var deferredByDNDCount: Int = 0

    var hourlyScreen: [Int] = Array(repeating: 0, count: 24)
    var longestSessionSeconds: Int = 0
    var currentSessionSeconds: Int = 0
    var sessionCount: Int = 0
    var consecutiveMicroCompleted: Int = 0

    var totalRestSeconds: Int { microRestSeconds + longRestSeconds }

    var complianceRate: Int? {
        let total = microTriggered + longTriggered
        guard total > 0 else { return nil }
        return Int(round(Double(microCompleted + longCompleted) / Double(total) * 100.0))
    }

    /// 实时估算眼疲劳风险分（与 daily_report.py 保持同一权重公式：30/25/25/20）
    var riskScore: Int {
        let sTime = min(Double(screenSeconds) / 3600.0 / 6.0, 1.0) * 30.0
        let sStreak = min(Double(longestSessionSeconds) / 60.0 / 45.0, 1.0) * 25.0
        let sRest: Double
        if let comp = complianceRate {
            sRest = (1.0 - Double(comp) / 100.0) * 25.0
        } else {
            sRest = screenSeconds > 1800 ? 12.0 : 0.0
        }
        let nightSec = nightScreenSeconds > 0
            ? nightScreenSeconds
            : (hourlyScreen[22] + hourlyScreen[23] + hourlyScreen[0...5].reduce(0, +))
        let sNight = min(Double(nightSec) / 3600.0, 1.0) * 20.0
        return Int(round(sTime + sStreak + sRest + sNight))
    }
}

final class Stats {

    static let shared = Stats()

    // MARK: - 单日持久化结构（兼容 v1 与 v2）

    private struct DayStats: Codable {
        var date: String
        var screenSeconds: Int
        var awaySeconds: Int
        var pausedSeconds: Int

        var microTriggered: Int
        var microCompleted: Int
        var microRestSeconds: Int

        var longTriggered: Int
        var longCompleted: Int
        var longRestSeconds: Int

        var hourlyScreen: [Int]
        var hourlyBreaks: [Int]

        var firstScreenAt: String?
        var lastScreenAt: String?
        var longestSessionSeconds: Int
        var sessionCount: Int

        // v2 扩展字段（向下兼容 v1）
        var microSnoozed: Int
        var microSkippedEarly: Int
        var longSnoozed: Int
        var longSkipped: Int
        var deferredByDNDCount: Int
        var blinkCount: Int
        var nightScreenSeconds: Int

        var updatedAt: String
        var version: Int

        static func empty(date: String) -> DayStats {
            DayStats(
                date: date,
                screenSeconds: 0, awaySeconds: 0, pausedSeconds: 0,
                microTriggered: 0, microCompleted: 0, microRestSeconds: 0,
                longTriggered: 0, longCompleted: 0, longRestSeconds: 0,
                hourlyScreen: Array(repeating: 0, count: 24),
                hourlyBreaks: Array(repeating: 0, count: 24),
                firstScreenAt: nil, lastScreenAt: nil,
                longestSessionSeconds: 0, sessionCount: 0,
                microSnoozed: 0, microSkippedEarly: 0,
                longSnoozed: 0, longSkipped: 0,
                deferredByDNDCount: 0, blinkCount: 0,
                nightScreenSeconds: 0,
                updatedAt: "", version: 2
            )
        }

        init(
            date: String,
            screenSeconds: Int, awaySeconds: Int, pausedSeconds: Int,
            microTriggered: Int, microCompleted: Int, microRestSeconds: Int,
            longTriggered: Int, longCompleted: Int, longRestSeconds: Int,
            hourlyScreen: [Int], hourlyBreaks: [Int],
            firstScreenAt: String?, lastScreenAt: String?,
            longestSessionSeconds: Int, sessionCount: Int,
            microSnoozed: Int, microSkippedEarly: Int,
            longSnoozed: Int, longSkipped: Int,
            deferredByDNDCount: Int, blinkCount: Int,
            nightScreenSeconds: Int,
            updatedAt: String, version: Int
        ) {
            self.date = date
            self.screenSeconds = screenSeconds
            self.awaySeconds = awaySeconds
            self.pausedSeconds = pausedSeconds
            self.microTriggered = microTriggered
            self.microCompleted = microCompleted
            self.microRestSeconds = microRestSeconds
            self.longTriggered = longTriggered
            self.longCompleted = longCompleted
            self.longRestSeconds = longRestSeconds
            self.hourlyScreen = hourlyScreen
            self.hourlyBreaks = hourlyBreaks
            self.firstScreenAt = firstScreenAt
            self.lastScreenAt = lastScreenAt
            self.longestSessionSeconds = longestSessionSeconds
            self.sessionCount = sessionCount
            self.microSnoozed = microSnoozed
            self.microSkippedEarly = microSkippedEarly
            self.longSnoozed = longSnoozed
            self.longSkipped = longSkipped
            self.deferredByDNDCount = deferredByDNDCount
            self.blinkCount = blinkCount
            self.nightScreenSeconds = nightScreenSeconds
            self.updatedAt = updatedAt
            self.version = version
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            date = try c.decode(String.self, forKey: .date)
            screenSeconds = try c.decodeIfPresent(Int.self, forKey: .screenSeconds) ?? 0
            awaySeconds = try c.decodeIfPresent(Int.self, forKey: .awaySeconds) ?? 0
            pausedSeconds = try c.decodeIfPresent(Int.self, forKey: .pausedSeconds) ?? 0
            microTriggered = try c.decodeIfPresent(Int.self, forKey: .microTriggered) ?? 0
            microCompleted = try c.decodeIfPresent(Int.self, forKey: .microCompleted) ?? 0
            microRestSeconds = try c.decodeIfPresent(Int.self, forKey: .microRestSeconds) ?? 0
            longTriggered = try c.decodeIfPresent(Int.self, forKey: .longTriggered) ?? 0
            longCompleted = try c.decodeIfPresent(Int.self, forKey: .longCompleted) ?? 0
            longRestSeconds = try c.decodeIfPresent(Int.self, forKey: .longRestSeconds) ?? 0
            hourlyScreen = try c.decodeIfPresent([Int].self, forKey: .hourlyScreen) ?? Array(repeating: 0, count: 24)
            hourlyBreaks = try c.decodeIfPresent([Int].self, forKey: .hourlyBreaks) ?? Array(repeating: 0, count: 24)
            firstScreenAt = try c.decodeIfPresent(String.self, forKey: .firstScreenAt)
            lastScreenAt = try c.decodeIfPresent(String.self, forKey: .lastScreenAt)
            longestSessionSeconds = try c.decodeIfPresent(Int.self, forKey: .longestSessionSeconds) ?? 0
            sessionCount = try c.decodeIfPresent(Int.self, forKey: .sessionCount) ?? 0

            microSnoozed = try c.decodeIfPresent(Int.self, forKey: .microSnoozed) ?? 0
            microSkippedEarly = try c.decodeIfPresent(Int.self, forKey: .microSkippedEarly) ?? 0
            longSnoozed = try c.decodeIfPresent(Int.self, forKey: .longSnoozed) ?? 0
            longSkipped = try c.decodeIfPresent(Int.self, forKey: .longSkipped) ?? 0
            deferredByDNDCount = try c.decodeIfPresent(Int.self, forKey: .deferredByDNDCount) ?? 0
            blinkCount = try c.decodeIfPresent(Int.self, forKey: .blinkCount) ?? 0
            nightScreenSeconds = try c.decodeIfPresent(Int.self, forKey: .nightScreenSeconds) ?? 0

            updatedAt = try c.decodeIfPresent(String.self, forKey: .updatedAt) ?? ""
            version = max(2, try c.decodeIfPresent(Int.self, forKey: .version) ?? 1)
        }
    }

    // MARK: - 状态

    private var day: DayStats
    private var currentSessionSeconds = 0
    private var awayStreakSeconds = 0
    private var consecutiveMicroCompleted = 0
    private var microBreakStart: Date?
    private var longBreakStart: Date?
    private var lastWrite = Date.distantPast
    private let writeInterval: TimeInterval = 15

    private let dirURL: URL
    private let dayFormatter: DateFormatter
    private let timeFormatter: DateFormatter
    private let stampFormatter: DateFormatter
    private let jsonEncoder: JSONEncoder

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        dirURL = base.appendingPathComponent("RestReminder/stats", isDirectory: true)
        try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)

        dayFormatter = DateFormatter()
        dayFormatter.locale = Locale(identifier: "en_US_POSIX")
        dayFormatter.dateFormat = "yyyy-MM-dd"

        timeFormatter = DateFormatter()
        timeFormatter.locale = Locale(identifier: "en_US_POSIX")
        timeFormatter.dateFormat = "HH:mm"

        stampFormatter = DateFormatter()
        stampFormatter.locale = Locale(identifier: "en_US_POSIX")
        stampFormatter.dateFormat = "yyyy-MM-dd HH:mm:ss"

        jsonEncoder = JSONEncoder()
        jsonEncoder.outputFormatting = [.prettyPrinted, .sortedKeys]

        let today = dayFormatter.string(from: Date())
        day = DayStats.empty(date: today)

        if let data = try? Data(contentsOf: fileURL(for: today)),
           let saved = try? JSONDecoder().decode(DayStats.self, from: data) {
            day = saved
            if day.hourlyScreen.count != 24 { day.hourlyScreen = Array(repeating: 0, count: 24) }
            if day.hourlyBreaks.count != 24 { day.hourlyBreaks = Array(repeating: 0, count: 24) }
            // 从 v1 文件平滑升级时，用 22:00–05:59 小时桶补齐夜间秒数基线
            let bucketNight = day.hourlyScreen[22] + day.hourlyScreen[23] + day.hourlyScreen[0..<6].reduce(0, +)
            if day.nightScreenSeconds < bucketNight {
                day.nightScreenSeconds = bucketNight
            }
        }
    }

    // MARK: - 只读快照（给 SwiftUI 面板实时渲染）

    var todaySnapshot: TodaySnapshot {
        rolloverIfNeeded()
        return TodaySnapshot(
            screenSeconds: day.screenSeconds,
            awaySeconds: day.awaySeconds,
            pausedSeconds: day.pausedSeconds,
            nightScreenSeconds: day.nightScreenSeconds,
            microTriggered: day.microTriggered,
            microCompleted: day.microCompleted,
            microSnoozed: day.microSnoozed,
            microSkippedEarly: day.microSkippedEarly,
            microRestSeconds: day.microRestSeconds,
            longTriggered: day.longTriggered,
            longCompleted: day.longCompleted,
            longSnoozed: day.longSnoozed,
            longSkipped: day.longSkipped,
            longRestSeconds: day.longRestSeconds,
            blinkCount: day.blinkCount,
            deferredByDNDCount: day.deferredByDNDCount,
            hourlyScreen: day.hourlyScreen,
            longestSessionSeconds: day.longestSessionSeconds,
            currentSessionSeconds: currentSessionSeconds,
            sessionCount: day.sessionCount,
            consecutiveMicroCompleted: consecutiveMicroCompleted
        )
    }

    // MARK: - 路径与跨天

    private func fileURL(for date: String) -> URL {
        dirURL.appendingPathComponent("\(date).json")
    }

    private func rolloverIfNeeded() {
        let today = dayFormatter.string(from: Date())
        guard today != day.date else { return }

        flush(force: true)

        currentSessionSeconds = 0
        awayStreakSeconds = 0
        consecutiveMicroCompleted = 0
        microBreakStart = nil
        longBreakStart = nil
        day = DayStats.empty(date: today)
    }

    // MARK: - 用眼 / 离开 / 暂停

    func recordFocus() {
        rolloverIfNeeded()

        let now = Date()
        let h = hourIndex(now)
        awayStreakSeconds = 0

        day.screenSeconds += 1
        day.hourlyScreen[h] += 1
        if h >= 22 || h < 6 {
            day.nightScreenSeconds += 1
        }

        currentSessionSeconds += 1
        if currentSessionSeconds == 1 { day.sessionCount += 1 }
        if currentSessionSeconds > day.longestSessionSeconds {
            day.longestSessionSeconds = currentSessionSeconds
        }

        if day.firstScreenAt == nil { day.firstScreenAt = timeFormatter.string(from: now) }
        day.lastScreenAt = timeFormatter.string(from: now)

        scheduleWriteIfNeeded()
    }

    /// 离开 1 秒。只有连续离开 ≥60 秒或强制熄屏/锁屏才真正算作「打断了连续用眼」。
    func recordAway(hardBreak: Bool = false) {
        rolloverIfNeeded()
        day.awaySeconds += 1
        awayStreakSeconds += 1
        if hardBreak || awayStreakSeconds >= 60 {
            endSession()
        }
        scheduleWriteIfNeeded()
    }

    func recordPaused() {
        rolloverIfNeeded()
        day.pausedSeconds += 1
        awayStreakSeconds += 1
        if awayStreakSeconds >= 60 {
            endSession()
        }
        scheduleWriteIfNeeded()
    }

    func recordBlinkReminder() {
        rolloverIfNeeded()
        day.blinkCount += 1
        scheduleWriteIfNeeded()
    }

    func recordDNDDeferral() {
        rolloverIfNeeded()
        day.deferredByDNDCount += 1
        scheduleWriteIfNeeded()
    }

    private func endSession() {
        currentSessionSeconds = 0
    }

    // MARK: - 微休息

    func microBreakStarted() {
        rolloverIfNeeded()
        day.microTriggered += 1
        microBreakStart = Date()
        // 注意：此处不再无条件调用 endSession()！
        // 若用户 1 秒跳过，连续用眼其实并没有中断，应继续累加。
        flush(force: true)
    }

    func microBreakSnoozed() {
        rolloverIfNeeded()
        day.microSnoozed += 1
        scheduleWriteIfNeeded()
    }

    func microBreakSkippedFromBanner() {
        rolloverIfNeeded()
        day.microTriggered += 1
        day.microSkippedEarly += 1
        consecutiveMicroCompleted = 0
        flush(force: true)
    }

    func microBreakEnded(naturally: Bool) {
        rolloverIfNeeded()
        let spent: Int
        if let start = microBreakStart {
            spent = max(0, Int(Date().timeIntervalSince(start).rounded()))
        } else {
            spent = 0
        }
        microBreakStart = nil
        day.microRestSeconds += spent

        if naturally {
            day.microCompleted += 1
            consecutiveMicroCompleted += 1
            day.hourlyBreaks[hourIndex(Date())] += 1
            endSession()
        } else if spent >= 8 {
            // 虽然提前退出了，但至少认真闭眼远眺了 8 秒以上，仍算打断连续盯屏
            day.hourlyBreaks[hourIndex(Date())] += 1
            endSession()
            consecutiveMicroCompleted = 0
        } else {
            // < 8 秒：视为早退/未真正休息，不重置连续用眼
            if spent < 5 {
                day.microSkippedEarly += 1
            }
            consecutiveMicroCompleted = 0
        }

        day.lastScreenAt = timeFormatter.string(from: Date())
        flush(force: true)
    }

    // MARK: - 大休息

    func longBreakTriggered() {
        rolloverIfNeeded()
        day.longTriggered += 1
        // 仅触发提醒时不切 session；真正开始并完成有效休息才切
        scheduleWriteIfNeeded()
    }

    func longBreakSnoozed() {
        rolloverIfNeeded()
        day.longSnoozed += 1
        scheduleWriteIfNeeded()
    }

    func longBreakSkipped(fromBanner: Bool = false) {
        rolloverIfNeeded()
        if fromBanner {
            day.longTriggered += 1
        }
        day.longSkipped += 1
        flush(force: true)
    }

    func longBreakStarted() {
        rolloverIfNeeded()
        longBreakStart = Date()
        flush(force: true)
    }

    func longBreakEnded(preview: Bool) {
        guard !preview, let start = longBreakStart else { return }
        rolloverIfNeeded()

        let seconds = max(0, Int(Date().timeIntervalSince(start).rounded()))
        longBreakStart = nil
        day.longRestSeconds += seconds

        if seconds >= 30 {
            day.longCompleted += 1
            day.hourlyBreaks[hourIndex(Date())] += 1
            endSession()
        } else {
            // 停留不足 30 秒视作提前跳过，但仍计入停留秒数
            day.longSkipped += 1
        }

        day.lastScreenAt = timeFormatter.string(from: Date())
        flush(force: true)
    }

    // MARK: - 写盘

    private func hourIndex(_ date: Date) -> Int {
        let h = Calendar.current.component(.hour, from: date)
        return min(max(h, 0), 23)
    }

    private func scheduleWriteIfNeeded() {
        if Date().timeIntervalSince(lastWrite) >= writeInterval {
            flush(force: false)
        }
    }

    func flush(force: Bool) {
        guard force || Date().timeIntervalSince(lastWrite) >= writeInterval else { return }
        lastWrite = Date()
        day.updatedAt = stampFormatter.string(from: lastWrite)
        day.version = 2

        guard let data = try? jsonEncoder.encode(day) else { return }
        try? data.write(to: fileURL(for: day.date), options: .atomic)
    }
}
