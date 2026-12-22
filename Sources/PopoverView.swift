import SwiftUI

// MARK: - 菜单栏现代 SwiftUI 弹窗仪表盘（Control Center Popover）

struct PopoverView: View {
    @ObservedObject var state: AppState

    private var accent: Color { state.activeTheme.accent.swiftUIColor }
    private var secondaryAccent: Color { state.activeTheme.secondaryAccent.swiftUIColor }

    var body: some View {
        VStack(spacing: 12) {
            headerBar

            if let deferred = state.deferredBreakKind {
                deferredNoticeCard(kind: deferred)
            }

            countdownHeroCard
            quickActionsSection
            todayStatsCard
            presenceFooter
        }
        .padding(14)
        .frame(width: 356)
        .fixedSize(horizontal: false, vertical: true)
        .background(
            ZStack {
                VisualEffectBlurView(material: .popover, blendingMode: .behindWindow)
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
            }
        )
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // MARK: 顶部状态栏

    private var headerBar: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(state.statusDotColor)
                .frame(width: 8, height: 8)
                .shadow(color: state.statusDotColor.opacity(0.6), radius: 4)

            Text(state.statusBadgeTitle)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)

            if state.isNightCareActive {
                HStack(spacing: 3) {
                    Image(systemName: "moon.fill")
                        .font(.system(size: 9))
                    Text("深夜护眼")
                        .font(.system(size: 10, weight: .medium))
                }
                .foregroundColor(accent)
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .background(accent.opacity(0.16))
                .clipShape(Capsule())
            }

            Spacer(minLength: 4)

            Button(action: { state.onOpenSettings?() }) {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 13))
                    .foregroundColor(.secondary)
                    .frame(width: 26, height: 26)
                    .background(Color.primary.opacity(0.06))
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .help("偏好设置")

            Menu {
                Button("预览 15 秒微休息动画") { state.onPreviewMicro?() }
                Button("预览大休息呼吸画面") { state.onPreviewLong?() }
                Button("预览休息前悬浮条") { state.onPreviewBanner?() }
                Button("演示一次眨眼节律") { state.onPreviewBlink?() }
                Divider()
                Button("打开昨日用眼报告") { state.onOpenYesterdayReport?() }
                Button("在访达中显示报告文件夹") { state.onRevealReportsFolder?() }
                Button("查看运行日志") { state.onOpenLogs?() }
                Divider()
                Button("退出 RestReminder") { state.onQuit?() }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.secondary)
                    .frame(width: 26, height: 26)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 26, height: 26)
            .background(Color.primary.opacity(0.06))
            .clipShape(Circle())
            .help("更多操作与预览")
        }
    }

    // MARK: 智能避让延迟横幅

    private func deferredNoticeCard(kind: PreBreakKind) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "video.badge.checkmark")
                .font(.system(size: 14))
                .foregroundColor(.orange)
            VStack(alignment: .leading, spacing: 1) {
                Text("\(kind == .long ? "大休息" : "微休息")已智能延后")
                    .font(.system(size: 12, weight: .semibold))
                Text(state.activeDNDReason?.label ?? "当前专注场景结束后将自动提醒")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }
            Spacer()
            Button("立即休") {
                if kind == .long {
                    state.onStartLongBreak?()
                } else {
                    state.onStartMicroBreak?()
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .tint(accent)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Color.orange.opacity(0.12))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.32), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: 双环实时倒计时主卡

    private var countdownHeroCard: some View {
        VStack(spacing: 12) {
            HStack(spacing: 14) {
                ringGauge(
                    title: "微休息",
                    icon: "leaf.fill",
                    enabled: state.microBreakEnabled,
                    remainingSeconds: state.microRemainingSeconds,
                    progress: state.microProgress,
                    subtitle: "每 \(state.microBreakIntervalMinutes)分 · \(state.microBreakDurationSeconds)秒",
                    color: accent
                )

                Divider()
                    .frame(height: 84)
                    .opacity(0.45)

                ringGauge(
                    title: "大休息",
                    icon: "cup.and.saucer.fill",
                    enabled: state.longBreakEnabled,
                    remainingSeconds: state.longRemainingSeconds,
                    progress: state.longProgress,
                    subtitle: state.restCountdownMinutes > 0
                        ? "每 \(state.targetMinutes)分 · 休 \(state.restCountdownMinutes)分"
                        : "每 \(state.targetMinutes)分 · 不限时",
                    color: secondaryAccent
                )
            }

            // 眨眼节律细进度条
            Button(action: { state.onPreviewBlink?() }) {
                HStack(spacing: 8) {
                    Image(systemName: "eye.fill")
                        .font(.system(size: 10.5))
                        .foregroundColor(state.blinkEnabled ? accent : .secondary)
                    Text("眨眼节律")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.secondary)

                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color.primary.opacity(0.08))
                            Capsule()
                                .fill(state.blinkEnabled ? accent.opacity(0.82) : Color.secondary.opacity(0.3))
                                .frame(width: max(4, geo.size.width * (state.blinkEnabled ? state.blinkProgress : 0)))
                                .animation(.linear(duration: 0.4), value: state.blinkProgress)
                        }
                    }
                    .frame(height: 4.5)

                    Text(state.blinkEnabled ? TimeFormatters.mmss(state.blinkSecondsLeft) : "已关闭")
                        .font(.system(size: 11, weight: .medium, design: .rounded).monospacedDigit())
                        .foregroundColor(.secondary)
                        .frame(width: 38, alignment: .trailing)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.primary.opacity(0.04))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)
            .help("点击立刻演示一次眨眼提醒")
        }
        .padding(14)
        .background(cardBackground)
    }

    private func ringGauge(
        title: String,
        icon: String,
        enabled: Bool,
        remainingSeconds: Int,
        progress: Double,
        subtitle: String,
        color: Color
    ) -> some View {
        VStack(spacing: 7) {
            ZStack {
                Circle()
                    .stroke(Color.primary.opacity(0.08), lineWidth: 6.5)

                Circle()
                    .trim(from: 0, to: enabled ? CGFloat(max(0.015, progress)) : 0)
                    .stroke(
                        AngularGradient(
                            gradient: Gradient(colors: [color.opacity(0.65), color]),
                            center: .center
                        ),
                        style: StrokeStyle(lineWidth: 6.5, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                    .animation(.easeInOut(duration: 0.35), value: progress)

                VStack(spacing: 1) {
                    Image(systemName: icon)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(enabled ? color : .secondary)
                    Text(enabled ? TimeFormatters.mmss(remainingSeconds) : "--:--")
                        .font(.system(size: 18, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundColor(enabled ? .primary : .secondary)
                }
            }
            .frame(width: 82, height: 82)

            VStack(spacing: 1) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                Text(enabled ? subtitle : "已关闭")
                    .font(.system(size: 10.5))
                    .foregroundColor(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: 快捷控制区

    private var quickActionsSection: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Button(action: { state.onStartLongBreak?() }) {
                    HStack(spacing: 6) {
                        Image(systemName: "cup.and.saucer.fill")
                            .font(.system(size: 12, weight: .semibold))
                        Text("立即大休")
                            .font(.system(size: 12.5, weight: .semibold))
                        Text(state.restCountdownMinutes > 0 ? "\(state.restCountdownMinutes)m" : "不限时")
                            .font(.system(size: 10.5, weight: .medium))
                            .opacity(0.8)
                    }
                    .foregroundColor(Color(white: 0.08))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8.5)
                    .background(accent.opacity(state.canStartBreakNow ? 0.94 : 0.35))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(!state.canStartBreakNow)

                Button(action: { state.onStartMicroBreak?() }) {
                    HStack(spacing: 5) {
                        Image(systemName: "leaf.fill")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(accent)
                        Text("立即微休")
                            .font(.system(size: 12.5, weight: .medium))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8.5)
                    .background(Color.primary.opacity(0.07))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(!state.canStartBreakNow)
            }

            HStack(spacing: 7) {
                smallPill(icon: "clock.arrow.circlepath", title: "+5分") {
                    state.onSnoozeNextBreak?(5)
                }

                smallPill(icon: "arrow.counterclockwise", title: "重置") {
                    state.onResetTimers?()
                }

                Menu {
                    Button("专注免打扰 30 分钟") { state.onSetManualDND?(30) }
                    Button("专注免打扰 1 小时") { state.onSetManualDND?(60) }
                    Button("专注免打扰 2 小时") { state.onSetManualDND?(120) }
                    if state.manualDNDRemainingText != nil {
                        Divider()
                        Button("结束手动免打扰") { state.onSetManualDND?(nil) }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: state.manualDNDRemainingText != nil ? "moon.zzz.fill" : "moon.zzz")
                            .font(.system(size: 10.5, weight: .medium))
                        Text(state.manualDNDRemainingText != nil ? "免打扰中" : "免打扰")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundColor(state.manualDNDRemainingText != nil ? .orange : .primary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 29)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .frame(maxWidth: .infinity)
                .frame(height: 29)
                .background(state.manualDNDRemainingText != nil ? Color.orange.opacity(0.16) : Color.primary.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 8.5, style: .continuous))

                smallPill(
                    icon: state.isManualPaused ? "play.fill" : "pause.fill",
                    title: state.isManualPaused ? "恢复" : "暂停",
                    highlight: state.isManualPaused
                ) {
                    state.onTogglePause?()
                }
            }
        }
    }

    private func smallPill(icon: String, title: String, highlight: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10.5, weight: .medium))
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
            }
            .foregroundColor(highlight ? accent : .primary)
            .frame(maxWidth: .infinity)
            .frame(height: 29)
            .background(highlight ? accent.opacity(0.18) : Color.primary.opacity(0.06))
            .clipShape(RoundedRectangle(cornerRadius: 8.5, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: 今日用眼摘要 + 24小时迷你柱图

    private var todayStatsCard: some View {
        let t = state.today
        let score = t.riskScore
        let (grade, gradeColor): (String, Color) = {
            if score < 25 { return ("优秀", Color(red: 0.20, green: 0.66, blue: 0.33)) }
            if score < 45 { return ("良好", Color(red: 0.26, green: 0.52, blue: 0.96)) }
            if score < 70 { return ("需注意", .orange) }
            return ("偏疲劳", .red)
        }()

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("今日用眼概览")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                HStack(spacing: 4) {
                    Circle()
                        .fill(gradeColor)
                        .frame(width: 6, height: 6)
                    Text("\(grade) · 风险 \(score)")
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundColor(gradeColor)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 2.5)
                .background(gradeColor.opacity(0.13))
                .clipShape(Capsule())
            }

            HStack(spacing: 8) {
                miniMetric(label: "累计用眼", value: TimeFormatters.humanDuration(t.screenSeconds))
                miniMetric(label: "最长连续", value: TimeFormatters.humanDuration(t.longestSessionSeconds))
                miniMetric(
                    label: "完成微/大休",
                    value: "\(t.microCompleted)/\(t.microTriggered) · \(t.longCompleted)/\(t.longTriggered)"
                )
            }

            // 24 小时用眼迷你柱图
            hourlySparkline(hourly: t.hourlyScreen)

            Button(action: { state.onOpenTodayReport?() }) {
                HStack {
                    Image(systemName: "chart.bar.doc.horizontal.fill")
                        .font(.system(size: 11.5))
                        .foregroundColor(accent)
                    Text("打开今日交互式用眼报告")
                        .font(.system(size: 12, weight: .medium))
                    Spacer()
                    if t.deferredByDNDCount > 0 {
                        Text("已避让 \(t.deferredByDNDCount) 次")
                            .font(.system(size: 10.5))
                            .foregroundColor(.secondary)
                    }
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(.secondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Color.primary.opacity(0.05))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .background(cardBackground)
    }

    private func miniMetric(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 10))
                .foregroundColor(.secondary)
            Text(value)
                .font(.system(size: 12.5, weight: .semibold, design: .rounded).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color.primary.opacity(0.035))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func hourlySparkline(hourly: [Int]) -> some View {
        let peak = max(hourly.max() ?? 1, 900)
        let currentHour = Calendar.current.component(.hour, from: Date())
        return VStack(spacing: 4) {
            HStack(alignment: .bottom, spacing: 2.5) {
                ForEach(0..<24, id: \.self) { h in
                    let val = h < hourly.count ? hourly[h] : 0
                    let ratio = CGFloat(val) / CGFloat(peak)
                    let isNight = (h >= 22 || h < 6)
                    let barColor: Color = {
                        if val <= 0 { return Color.primary.opacity(0.07) }
                        if h == currentHour { return accent }
                        if isNight { return Color.orange.opacity(0.75) }
                        return secondaryAccent.opacity(0.72)
                    }()
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(barColor)
                        .frame(maxWidth: .infinity)
                        .frame(height: max(3, 28 * ratio))
                }
            }
            .frame(height: 30, alignment: .bottom)

            HStack {
                Text("0时")
                Spacer()
                Text("6时")
                Spacer()
                Text("12时")
                Spacer()
                Text("18时")
                Spacer()
                Text("23时")
            }
            .font(.system(size: 9.5).monospacedDigit())
            .foregroundColor(.secondary.opacity(0.75))
        }
    }

    // MARK: 底部在场信号诊断行

    private var presenceFooter: some View {
        let cam = state.smartContext.cameraActive
        let mic = state.smartContext.micActive
        let fs = state.smartContext.fullscreenAppName

        var tags: [String] = []
        tags.append("空闲 \(state.lastIdleSeconds)s")
        if state.mediaPlaying { tags.append("媒体播放") }
        if cam { tags.append("摄像头占用") }
        if mic { tags.append("麦克风占用") }
        if let f = fs { tags.append("全屏:\(f)") }
        if !state.mediaPlaying && !cam && !mic && fs == nil {
            tags.append("无媒体/通话")
        }

        return HStack(spacing: 5) {
            Image(systemName: "antenna.radiowaves.left.and.right")
                .font(.system(size: 10))
                .foregroundColor(.secondary)
            Text(tags.joined(separator: " · "))
                .font(.system(size: 10.5))
                .foregroundColor(.secondary)
                .lineLimit(1)
            Spacer()
            Text("v2.0")
                .font(.system(size: 10, design: .monospaced))
                .foregroundColor(.secondary.opacity(0.6))
        }
        .padding(.horizontal, 4)
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(Color.primary.opacity(0.045))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.8)
            )
    }
}
