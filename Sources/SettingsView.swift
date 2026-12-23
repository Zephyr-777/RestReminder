import SwiftUI

// MARK: - 原生 macOS 独立设置窗口（5 大分区）

struct SettingsView: View {
    @ObservedObject var state: AppState

    private var accent: Color { state.activeTheme.accent.swiftUIColor }
    private var selectedSection: SettingsSection { state.selectedSettingsSection }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    sectionHeader
                    sectionContent
                }
                .padding(22)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(width: 680, height: 530)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "eye.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(accent)
                    .frame(width: 28, height: 28)
                    .background(accent.opacity(0.16))
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text("RestReminder")
                        .font(.system(size: 13.5, weight: .semibold))
                    Text("护眼助手 2.0")
                        .font(.system(size: 10.5))
                        .foregroundColor(.secondary)
                }
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 12)

            ForEach(SettingsSection.allCases) { sec in
                Button(action: { state.selectedSettingsSection = sec }) {
                    HStack(spacing: 9) {
                        Image(systemName: sec.icon)
                            .font(.system(size: 12.5, weight: .medium))
                            .frame(width: 18)
                            .foregroundColor(selectedSection == sec ? accent : .secondary)
                        Text(sec.rawValue)
                            .font(.system(size: 13, weight: selectedSection == sec ? .semibold : .regular))
                        Spacer()
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7.5)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(selectedSection == sec ? accent.opacity(0.14) : Color.clear)
                    )
                }
                .buttonStyle(.plain)
            }

            Spacer()

            if state.isNightCareActive {
                HStack(spacing: 6) {
                    Image(systemName: "moon.fill")
                        .font(.system(size: 11))
                        .foregroundColor(accent)
                    Text("当前为深夜护眼暖色")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(accent.opacity(0.10))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }
        .padding(14)
        .frame(width: 176)
        .background(Color.primary.opacity(0.025))
    }

    private var sectionHeader: some View {
        HStack {
            Text(selectedSection.rawValue)
                .font(.system(size: 20, weight: .semibold))
            Spacer()
        }
    }

    @ViewBuilder
    private var sectionContent: some View {
        switch selectedSection {
        case .rhythm:   rhythmTab
        case .smartDND: smartDNDTab
        case .visual:   visualTab
        case .reports:  reportsTab
        case .general:  generalTab
        }
    }

    // MARK: 1. 休息节律

    private var rhythmTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            settingsCard(title: "🌱 微休息（泪膜重涂操）", subtitle: "每 15 分钟 15 秒，闭眼泵压睑板腺 + 远眺松睫状肌") {
                Toggle("启用微休息", isOn: $state.microBreakEnabled)

                HStack {
                    Text("触发间隔")
                    Spacer()
                    Picker("", selection: $state.microBreakIntervalMinutes) {
                        Text("10 分钟").tag(10)
                        Text("15 分钟（推荐）").tag(15)
                        Text("20 分钟").tag(20)
                        Text("25 分钟").tag(25)
                    }
                    .labelsHidden()
                    .frame(width: 150)
                }

                HStack {
                    Text("休息时长")
                    Spacer()
                    Picker("", selection: $state.microBreakDurationSeconds) {
                        Text("10 秒").tag(10)
                        Text("15 秒（推荐）").tag(15)
                        Text("20 秒").tag(20)
                    }
                    .labelsHidden()
                    .frame(width: 150)
                }

                HStack {
                    Text("防误触宽限期")
                    Spacer()
                    Picker("", selection: $state.microGraceSeconds) {
                        Text("关闭（0 秒）").tag(0)
                        Text("2 秒（推荐）").tag(2)
                        Text("3 秒").tag(3)
                    }
                    .labelsHidden()
                    .frame(width: 150)
                }

                HStack {
                    Text("正在打字时前几秒的惯性敲键不会意外跳过，按 Esc 始终可退。")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                    Spacer()
                    Button("预览微休息") { state.onPreviewMicro?() }
                        .controlSize(.small)
                }
            }

            settingsCard(title: "☕️ 大休息（深度恢复）", subtitle: "长时间用眼后起身走动、喝水与呼吸放松") {
                Toggle("启用大休息", isOn: $state.longBreakEnabled)

                HStack {
                    Text("提醒周期")
                    Spacer()
                    Picker("", selection: $state.targetMinutes) {
                        Text("30 分钟").tag(30)
                        Text("40 分钟").tag(40)
                        Text("45 分钟（推荐）").tag(45)
                        Text("50 分钟").tag(50)
                        Text("60 分钟").tag(60)
                    }
                    .labelsHidden()
                    .frame(width: 150)
                }

                HStack {
                    Text("休息倒计时")
                    Spacer()
                    Picker("", selection: $state.restCountdownMinutes) {
                        Text("3 分钟").tag(3)
                        Text("5 分钟（推荐）").tag(5)
                        Text("10 分钟").tag(10)
                        Text("不限时（手动结束）").tag(0)
                    }
                    .labelsHidden()
                    .frame(width: 150)
                }

                HStack {
                    Text("进入前提醒时长")
                    Spacer()
                    Picker("", selection: $state.sleepLeadSeconds) {
                        Text("5 秒").tag(5)
                        Text("8 秒（推荐）").tag(8)
                        Text("15 秒").tag(15)
                    }
                    .labelsHidden()
                    .frame(width: 150)
                }

                HStack {
                    Spacer()
                    Button("预览大休息完整流程") { state.onPreviewLong?() }
                        .controlSize(.small)
                }
            }

            settingsCard(title: "😌 眨眼节律（周边视觉轻提示）", subtitle: "不弹窗不出声，只让菜单栏眼睛轻眨并缓缓变暗") {
                Toggle("启用眨眼节律", isOn: $state.blinkEnabled)

                HStack {
                    Text("提醒间隔")
                    Spacer()
                    Picker("", selection: $state.blinkIntervalMinutes) {
                        Text("3 分钟").tag(3)
                        Text("5 分钟（推荐）").tag(5)
                        Text("10 分钟").tag(10)
                        Text("20 分钟").tag(20)
                    }
                    .labelsHidden()
                    .frame(width: 150)
                }

                Toggle("屏幕边缘柔和呼吸光晕（随当前主题变色）", isOn: $state.blinkHaloEnabled)

                HStack {
                    Spacer()
                    Button("演示一次眨眼") { state.onPreviewBlink?() }
                        .controlSize(.small)
                }
            }
        }
    }

    // MARK: 2. 防打扰与提醒

    private var smartDNDTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            settingsCard(title: "⏳ 休息前悬浮倒计时条", subtitle: "到点前在屏幕顶部轻柔提示，不抢键盘焦点，随时推迟或跳过") {
                Toggle("启用休息前预热倒计时条", isOn: $state.preBreakWarningEnabled)

                HStack {
                    Text("提前预警时长")
                    Spacer()
                    Picker("", selection: $state.preBreakWarningSeconds) {
                        Text("5 秒（推荐）").tag(5)
                        Text("10 秒").tag(10)
                        Text("15 秒").tag(15)
                        Text("20 秒").tag(20)
                    }
                    .labelsHidden()
                    .frame(width: 150)
                }
                .disabled(!state.preBreakWarningEnabled)

                HStack {
                    Spacer()
                    Button("预览悬浮倒计时条") { state.onPreviewBanner?() }
                        .controlSize(.small)
                }
            }

            settingsCard(title: "🛡️ 智能场景避让（Smart DND）", subtitle: "检测到高打扰场景时自动延后全屏遮罩，结束后再温和补休") {
                Toggle("启用智能防打扰避让", isOn: $state.smartDNDEnabled)

                VStack(alignment: .leading, spacing: 8) {
                    Toggle("摄像头使用中自动避让（视频会议 / FaceTime / 录播）", isOn: $state.smartDNDAvoidCamera)
                    Toggle("麦克风使用中自动避让（语音通话 / 线上讨论）", isOn: $state.smartDNDAvoidMic)
                    Toggle("演示与全屏影音自动避让（Keynote / PPT / 视频全屏）", isOn: $state.smartDNDAvoidFullscreen)
                }
                .padding(.leading, 12)
                .disabled(!state.smartDNDEnabled)
            }

            settingsCard(title: "🚶 在场与提醒方式", subtitle: "决定无操作暂停阈值以及大休息结束引导后的动作") {
                HStack {
                    Text("无操作多久算离开")
                    Spacer()
                    Picker("", selection: $state.awayThresholdMinutes) {
                        Text("3 分钟").tag(3)
                        Text("5 分钟（推荐）").tag(5)
                        Text("8 分钟").tag(8)
                        Text("10 分钟").tag(10)
                    }
                    .labelsHidden()
                    .frame(width: 150)
                }

                Toggle("大休息到点自动进入呼吸休息画面（推荐）", isOn: $state.loopVideoEnabled)
                Toggle("到点强制熄屏（仅在关闭呼吸画面时生效，或直接熄灭显示器）", isOn: $state.forceSleepEnabled)
                Toggle("提示音（Glass）", isOn: $state.soundEnabled)
                Toggle("语音播报提醒", isOn: $state.voiceEnabled)
            }
        }
    }

    // MARK: 3. 视觉与呼吸

    private var visualTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            settingsCard(title: "🎨 护眼视觉主题", subtitle: "所有遮罩、光晕、进度条与 4K 呼吸引擎即时同步") {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    ForEach(RestTheme.allCases) { theme in
                        themeCard(theme)
                    }
                }
            }

            settingsCard(title: "🌙 深夜护眼自动切暖", subtitle: "熬夜用电脑时自动切换低蓝光「琥珀暖夜」配色并给出轻柔夜歇提醒") {
                Toggle("深夜时段自动切换为「琥珀暖夜」", isOn: $state.nightCareEnabled)

                HStack {
                    Text("深夜起止时段")
                    Spacer()
                    Picker("", selection: $state.nightCareStartHour) {
                        ForEach([20, 21, 22, 23, 0], id: \.self) { h in
                            Text(String(format: "%02d:00", h)).tag(h)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 84)
                    Text("至")
                        .foregroundColor(.secondary)
                    Picker("", selection: $state.nightCareEndHour) {
                        ForEach([5, 6, 7, 8], id: \.self) { h in
                            Text(String(format: "%02d:00", h)).tag(h)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 84)
                }
                .disabled(!state.nightCareEnabled)
            }

            settingsCard(title: "🌬️ 4K 呼吸引擎与引导节律", subtitle: "Apple Silicon GPU 原生 60fps 渲染，零拉伸模糊") {
                Toggle("启用 4K 原生实时 Metal 呼吸引擎（关闭则使用经典 MP4 影片）", isOn: $state.proceduralRendererEnabled)

                VStack(spacing: 7) {
                    ForEach(BreathingPattern.allCases) { pat in
                        Button(action: { state.breathingPattern = pat }) {
                            HStack {
                                Image(systemName: state.breathingPattern == pat ? "checkmark.circle.fill" : "circle")
                                    .foregroundColor(state.breathingPattern == pat ? accent : .secondary)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(pat.displayName)
                                        .font(.system(size: 12.5, weight: .semibold))
                                    Text(pat.subtitle)
                                        .font(.system(size: 11))
                                        .foregroundColor(.secondary)
                                }
                                Spacer()
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(state.breathingPattern == pat ? accent.opacity(0.12) : Color.primary.opacity(0.035))
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }

                Toggle("大休息画面显示体态与护眼小贴士", isOn: $state.longBreakTipEnabled)
                Toggle("在菜单栏眼睛图标旁显示简洁倒计时（如 12m）", isOn: $state.showCountdownInMenuBar)
            }
        }
    }

    private func themeCard(_ theme: RestTheme) -> some View {
        let selected = (state.selectedTheme == theme)
        return Button(action: { state.selectedTheme = theme }) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(
                            RadialGradient(
                                colors: [theme.accent.swiftUIColor.opacity(0.8), theme.bgInner.swiftUIColor, theme.bgOuter.swiftUIColor],
                                center: .center,
                                startRadius: 2,
                                endRadius: 26
                            )
                        )
                    Circle()
                        .fill(Color.white.opacity(0.85))
                        .frame(width: 8, height: 8)
                        .blur(radius: 2)
                }
                .frame(width: 40, height: 40)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text(theme.displayName)
                            .font(.system(size: 12.5, weight: .semibold))
                        if selected {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundColor(theme.accent.swiftUIColor)
                        }
                    }
                    Text(theme.tagline)
                        .font(.system(size: 10.5))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(9)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(selected ? theme.accent.swiftUIColor.opacity(0.12) : Color.primary.opacity(0.035))
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(selected ? theme.accent.swiftUIColor.opacity(0.65) : Color.primary.opacity(0.08), lineWidth: selected ? 1.5 : 1)
                    )
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: 4. 报告与数据

    private var reportsTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            settingsCard(title: "📊 交互式用眼播报（v2）", subtitle: "离线单文件 HTML，支持今日详情 / 近 7 天周报 / 30 天深夜热力图与深浅主题切换") {
                HStack(spacing: 10) {
                    Button("打开今日报告") { state.onOpenTodayReport?() }
                        .buttonStyle(.borderedProminent)
                        .tint(accent)
                    Button("打开昨日报告") { state.onOpenYesterdayReport?() }
                    Button("在访达中查看报告目录") { state.onRevealReportsFolder?() }
                }

                Divider().padding(.vertical, 2)

                VStack(alignment: .leading, spacing: 4) {
                    Text("统计口径已升级（v2）：")
                        .font(.system(size: 12, weight: .semibold))
                    Text("• 修复了「最长连续用眼恒为 15 分钟」的旧版口径：早退跳过微休息不再错误切断连续会话。\n• 新增记录：推迟次数、早退跳过、智能免打扰避让次数、眨眼节律与深夜用眼精确秒数。\n• 100% 保留并兼容全部历史统计 JSON 数据。")
                        .font(.system(size: 11.5))
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            settingsCard(title: "📁 本地数据与隐私", subtitle: "全部本地记账，零网络请求、零云端上传") {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("数据目录")
                            .font(.system(size: 12.5, weight: .medium))
                        Text(Paths.support)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Button("在访达中打开") { state.onRevealDataFolder?() }
                        .controlSize(.small)
                }
            }
        }
    }

    // MARK: 5. 通用

    private var generalTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            settingsCard(title: "🚀 启动与系统集成", subtitle: "开机常驻右上角菜单栏，不占 Dock 空间") {
                Toggle("开机自动启动（LaunchAgent）", isOn: Binding(
                    get: { state.autostartEnabled },
                    set: { newVal in
                        state.autostartEnabled = newVal
                        state.onToggleAutostart?(newVal)
                    }
                ))
            }

            settingsCard(title: "🛠️ 诊断与维护", subtitle: "查看运行日志或恢复默认参数") {
                HStack(spacing: 10) {
                    Button("打开调试日志") { state.onOpenLogs?() }
                    Button("恢复默认设置") { state.onResetDefaults?() }
                }
            }

            settingsCard(title: "ℹ️ 关于 RestReminder 2.0", subtitle: "专为长时间面对屏幕与干眼人群打造的 macOS 原生护眼工具") {
                Text("渲染引擎：\(BreakOverlay.isProceduralAvailable ? "Apple Metal 4K 原生加速已就绪" : "经典循环视频模式")")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                Text("配置域：\(AppDefaults.suiteIdentifier)（已统一裸二进制与 .app 配置存储）")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.secondary)
            }
        }
    }

    // MARK: 卡片组件

    private func settingsCard<Content: View>(title: String, subtitle: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13.5, weight: .semibold))
                Text(subtitle)
                    .font(.system(size: 11.5))
                    .foregroundColor(.secondary)
            }
            Divider().opacity(0.6)
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(0.035))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.8)
                )
        )
    }
}
