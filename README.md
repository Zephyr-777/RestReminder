# RestReminder 2.0 · 专为干眼症与高频用屏人群打造的 macOS 护眼小组件

> 一个常驻 macOS 菜单栏的原生护眼与休息提醒工具。它在**不打断你思路**的前提下，通过现代 SwiftUI 控制中心仪表盘、休息前悬浮预热条、智能会议/通话避让、4K Metal 实时呼吸引擎与交互式用眼播报，把「眨眼、远眺、起身」自然融入你的日常节奏。

[![Platform](https://img.shields.io/badge/macOS-13%2B%20Apple%20Silicon-1a73e8)](https://github.com/Zephyr-777/RestReminder)
[![Version](https://img.shields.io/badge/Version-2.0.0-0ea5a0)](https://github.com/Zephyr-777/RestReminder/releases)
[![Language](https://img.shields.io/badge/Swift-SwiftUI%20%2B%20Metal-orange)](https://swift.org)
[![License](https://img.shields.io/badge/License-MIT-34a853)](LICENSE)
[![Dependencies](https://img.shields.io/badge/dependencies-none-34a853)](#)

🌐 **[官网 / 介绍页](https://zephyr-777.github.io/RestReminder/)** · 🍎 [English](README.en.md)

<p align="center">
  <img src="docs/images/dashboard-v2.jpg" alt="RestReminder 2.0 极光青仪表盘" width="46%" />
  &nbsp;&nbsp;
  <img src="docs/images/dashboard-night.jpg" alt="RestReminder 2.0 深夜护眼琥珀暖夜仪表盘" width="46%" />
</p>

<p align="center"><sub>左：全新 SwiftUI 状态栏仪表盘（极光青） · 右：22:00–06:00 自动切换低蓝光「琥珀暖夜」模式</sub></p>

---

## 为什么做这个

市面上大多数护眼软件的做法是**突然弹一个窗口**，你条件反射点「稍后提醒」，然后它继续弹。

问题出在打断方式与频率上。一个每 15 分钟突然抢占屏幕的东西，本质上是一天 30 多次强制中断；到第三天，它就从「提醒」变成了「噪音」——而人一旦开始下意识地关掉提醒，这套机制就彻底失效了。

所以 RestReminder 的设计前提是：**提醒不应该暴力打断心流，而应该顺着你的节奏温柔接入。**

在 2.0 版本中，它完成了从「轻量菜单工具」到「全套护眼工作台」的全面升级：

1. **左键现代控制中心仪表盘 + 右键极速菜单**：双环实时倒计时、一键大休/微休/推迟/免打扰、今日 24h 迷你柱图一眼看完。
2. **休息前悬浮预热条 + 智能会议避让**：不再突然黑屏打断打字，也不在视频会议或全屏演示时糊脸。
3. **4K 原生实时 Metal 呼吸引擎 + 4 套护眼主题 + 深夜自动切暖**：60fps GPU 实时绽放光晕，同步 3 种科学呼吸引导节律。
4. **修复统计口径 + 全新交互式离线播报**：支持深浅主题切换、任意历史日回顾、近 7 天周报与 14 天 × 24 小时深夜用眼热力图。

---

## 核心功能一览

### 🎛️ 状态栏控制中心 & 独立偏好设置

- **左键点击眼睛图标**：展开控制中心风格无边框圆角仪表盘，顶部紧贴菜单栏下方，完整呈现微休息/大休息双环实时进度、眨眼节律条、快捷推迟与免打扰开关、今日用眼风险分与 24 小时迷你柱图。
- **右键点击眼睛图标**：弹出极简原生快捷菜单（立即大休 / 立即微休 / 推迟 5 分钟 / 重置 / 暂停 / 报告 / 设置）。
- **5 分区原生偏好设置窗口**：休息节律、防打扰与提醒、视觉与呼吸、报告与数据、通用启动全部可视化配置，还可选在菜单栏眼睛旁展示紧凑倒计时（如 `12m`）。

![RestReminder 2.0 偏好设置窗口](docs/images/settings-v2.jpg)

---

### ⏳ 休息前悬浮预热条 & 智能场景避让（Smart DND）

到点前 5 秒（可选 5 / 10 / 15 / 20 秒），当前鼠标所在屏幕顶部会轻柔滑入一条**不抢键盘焦点**的磨砂玻璃预热条——你手头正在写的代码或文档可以照常敲完，随时点 `+2分`、`+5分`、`立即` 或 `跳过`：

![休息前悬浮倒计时预热条](docs/images/prebreak-banner.jpg)

同时内置**只读硬件/窗口级智能避让**（不触发摄像头或麦克风权限弹窗）：
- **视频会议自动避让**：通过 CoreMediaIO 检测摄像头占用状态。
- **语音通话自动避让**：通过 CoreAudio 检测麦克风占用状态。
- **演示与全屏影音自动避让**：检测 Keynote / PPT / 视频全屏播放。
- 命中避让时自动延后全屏遮罩，并在通话或演示结束后缓冲 10 秒再温和补休；面板中也支持手动开启 `30 分钟 / 1 小时 / 2 小时` 专注免打扰。

---

### 🌱 微休息 2.0：每 15 分钟，15 秒四步泪膜重涂操

针对干眼症患者「长时间盯屏眨眼率骤降、不完全眨眼超过 50%」的核心痛点，15 秒内屏幕带节拍依次引导四个眼科临床动作：

| 步骤 | 时间 | 做什么 | 为什么 |
|---|---|---|---|
| 1 | 0 – 2.5s | **闭紧双眼 2 秒** | 上下睑缘完全贴合，机械泵压睑板腺分泌脂质 |
| 2 | 2.5 – 6s | **自然睁开，缓慢眨眼** | 脂质层铺开，完成一次完整的泪膜重涂 |
| 3 | 6s – 收尾前 4s | **看向 6 米以外** | 睫状肌从持续收缩中松开 |
| 4 | **最后 4 秒** | **记得多眨眼**（图标当场眨两下） | 从遮罩回到内容的那一刻，最容易忘的就是眨眼 |

2.0 新增 **2 秒防误触宽限期**（打字瞬间不再因惯性敲键误杀休息）、**4 步进度指示点**、**连击激励提示**，以及底部显式 `推迟 2 分钟 (S)` 与 `提前跳过 (Esc)` 胶囊按钮，副屏同步安静陪衬：

![微休息 2.0 全屏指引](docs/images/micro-break-v2.jpg)

---

### ☕️ 大休息 2.0：4K 原生实时 Metal 呼吸引擎 & 深夜自动切暖

每 45 分钟（或随时点「立即大休」`⌘B`），先展示带护眼体态小贴士的柔和全屏引导，随后无缝过渡至 **Apple Silicon Metal 60fps 实时渲染的 4K 呼吸光晕**（零 1080p 拉伸模糊，同时保留 `rest-loop.mp4` 作为可选回退）：

![大休息 2.0 全屏引导](docs/images/long-break-v2.jpg)

支持 **3 种科学呼吸引导节律**（画面光环与莲华实时同步吸/屏/呼相位与倒计时）与 **4 套护眼主题**（极光青 / 林间苔绿 / 琥珀暖夜 / 暮色星蓝），并在 **22:00 – 06:00 自动切入低蓝光「琥珀暖夜」**：

<p align="center">
  <img src="docs/images/breath-metal-4k.jpg" alt="4K Metal 呼吸引擎 · 极光青" width="48%" />
  &nbsp;
  <img src="docs/images/breath-amber-night.jpg" alt="4K Metal 呼吸引擎 · 深夜琥珀暖夜" width="48%" />
</p>

<p align="center"><sub>左：5.5s 共振呼吸 · 极光青（日间） · 右：22:00 后自动切入低蓝光「琥珀暖夜」与深夜护眼提示</sub></p>

---

### 😌 眨眼节律：每 5 分钟，只动一下眼睛

一小时 12 次的高频通道**绝不弹窗、不出声、不遮挡**，只通过周边视觉诱发镜像性眨眼反射：
- 菜单栏那只眼睛做一次 0.8 秒闭合动画（睁 → 半闭变暗 → 睁开）。
- 两次之间最后 30% 时间图标缓缓变暗到 60%，余光扫到顺手眨眼即可恢复。
- 可选屏幕四周极淡呼吸光晕（2.0 起自动跟随当前主题色，深夜自动切为柔暖琥珀）。

![菜单栏图标状态](docs/images/icon-states.png)

---

### 📊 交互式离线用眼播报（v2）

App 每秒记账落盘为明文 JSON（2.0 修复了旧版早退微休息错误截断「最长连续用眼」的口径问题，并新增推迟、早退、智能避让、眨眼与深夜用眼精确统计，100% 向下兼容历史数据）。

一键生成的**单文件离线 HTML 报告**（无外链、内置深浅色主题切换）内嵌近 30 天完整数据集，支持三大交互视图：
1. **今日详情（可自由切换任意历史日）**：4 大 KPI、24 小时日间/深夜双色柱图、时间构成环形图、双轨执行与行为漏斗、眼疲劳风险仪表盘与近 7 日对照。
2. **近 7 天周报**：周度总用眼 / 深夜占比 / 达成率 / 堆叠对比图与自动归纳的护眼洞察。
3. **30 天趋势与 14 天 × 24 小时作息热力图**：一眼定位熬夜高负荷窗口，点击任意行或趋势点直接跳转当日详情。

![交互式用眼播报 · 今日详情](docs/images/report-day.jpg)

![交互式用眼播报 · 14 天 × 24 小时深夜热力图与 30 天趋势](docs/images/report-heatmap.jpg)

---

## 快速开始

### 环境要求

- **macOS 13 (Ventura) 及以上 · Apple Silicon**（Intel 机器请将 `build.sh` 中的 `-target` 改为 `x86_64-apple-macosx13.0`）
- Xcode Command Line Tools：`xcode-select --install`

无 Xcode 工程、无 SwiftPM、零第三方依赖，`build.sh` 的核心就是一条 `swiftc` 命令。

### 安装

```bash
git clone https://github.com/Zephyr-777/RestReminder.git
cd RestReminder
./install.sh
```

`install.sh` 会自动完成：编译签名 → 停止旧实例 → 部署常驻二进制与播报工具到 `~/Library/Application Support/RestReminder` → 注册开机自启 LaunchAgent → 启动并校验状态栏就绪。

### 卸载

```bash
launchctl bootout "gui/$(id -u)/com.zephyr777.restreminder" 2>/dev/null || true
killall RestReminder 2>/dev/null || true
rm -f  ~/Library/LaunchAgents/com.zephyr777.restreminder.plist
rm -rf ~/Library/Application\ Support/RestReminder   # 含历史统计，删前请确认
rm -rf ~/Library/Logs/RestReminder
```

---

## 用眼统计与命令行用法

```bash
python3 ~/Library/Application\ Support/RestReminder/tools/daily_report.py              # 生成今日交互式报告
python3 ~/Library/Application\ Support/RestReminder/tools/daily_report.py --date 2026-12-21
python3 ~/Library/Application\ Support/RestReminder/tools/daily_report.py --days 30    # 自定义趋势窗口
python3 ~/Library/Application\ Support/RestReminder/tools/screentime.py --diagnose     # 验证 Apple ScreenTime 权限
```

---

## 数据与隐私

- **100% 本地处理**：零网络请求、无账号、无遥测、无崩溃上报。
- 统计数据为明文 JSON，存放在 `~/Library/Application Support/RestReminder/stats/`，随时可查看或删除。
- 智能会议避让仅通过 CoreMediaIO / CoreAudio 只读属性查询设备运行状态，**绝不采集音视频，也不会弹出摄像头/麦克风授权框**。
- 读取 Apple 屏幕使用时间（`knowledgeC.db`）为可选功能，不授权亦不影响其余全部功能。

---

## 项目结构

```
Sources/
  main.swift              入口，含调试 flag 检测
  AppDelegate.swift       主逻辑：双轨调度、预热条、智能避让、状态栏控制中心面板/右键菜单、自启
  AppState.swift          响应式状态中心（AppDelegate ↔ SwiftUI 双向桥接）
  PopoverView.swift       状态栏 SwiftUI 实时仪表盘面板（双环倒计时、快捷操作、24h 迷你柱图）
  SettingsView.swift      5 分区原生 macOS 偏好设置窗口
  PreBreakBanner.swift    休息前不抢焦点悬浮倒计时条（+2分 / +5分 / 立即 / 跳过）
  BreathMetalView.swift   4K 原生实时 Metal GPU 呼吸引擎（60fps、4 主题、3 节律）
  Config.swift            统一 AppDefaults 配置域、视觉主题、呼吸引导节律、护眼贴士
  Paths.swift             运行时目录约定（全部落在 ~/Library）
  Presence.swift          在场判定 + 只读摄像头/麦克风/全屏 Smart DND 检测
  Stats.swift             v2 每秒记账并落盘（兼容 v1 历史 JSON，修复最长连续会话口径）
  BlinkReminder.swift     眨眼节律：菜单栏动画、图标渐干、主题自适应边缘光晕
  MicroBreakOverlay.swift 微休息全屏指引（四步动作节拍 + 防误触宽限期 + 底部交互胶囊）
  BreakOverlay.swift      大休息全屏提醒 + 4K 呼吸引擎 / 经典循环画面（双屏修复）
  OverlayWindow.swift     遮罩窗口基类（层级 / 键盘接管 / 多屏）
  Logging.swift           线程安全、自愈句柄、带轮转的调试日志
tools/
  daily_report.py         v2 交互式离线 HTML 播报（深浅主题、周报、30 天趋势、深夜热力图）
  screentime.py           Apple 屏幕使用时间读取器（knowledgeC.db）
assets/
  rest-loop.mp4           15 秒无缝循环的呼吸画面（经典回退素材）
  render-breath.swift     该画面的逐帧渲染脚本（Core Graphics）
docs/
  index.html              官网介绍页（GitHub Pages 从这里发布）
  design/                 循环画面、呼吸着色器与实现笔记
  images/                 应用截图与展示素材
```

---

## 开发与调试入口

```bash
./build.sh    # 仅编译，产出 ./RestReminder.app
./install.sh  # 编译 + 部署 + 注册自启 + 重启
```

调试期间可在 `/tmp` 下创建对应 flag 立即预览各模块：

```bash
touch /tmp/rr_preview_popover.flag   # 展开控制中心仪表盘（4 秒自动收起）
touch /tmp/rr_preview_settings.flag  # 打开偏好设置窗口
touch /tmp/rr_preview_banner.flag    # 预览休息前悬浮预热条
touch /tmp/rr_preview_micro.flag     # 预览 15 秒微休息
touch /tmp/rr_preview.flag           # 预览大休息与 4K Metal 呼吸画面
touch /tmp/rr_preview_blink.flag     # 演示一次眨眼节律
touch /tmp/rr_preview_halo.flag      # 单独预览主题自适应边缘光晕
touch /tmp/rr_preview_report.flag    # 生成并打开今日交互式播报
```

---

## License

[MIT](LICENSE) © 2026 Zephyr
