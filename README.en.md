# RestReminder 2.0

> A native macOS menu bar eye-care & rest companion designed for dry eyes and heavy screen users. With a modern SwiftUI Control Center dashboard, non-intrusive pre-break floating pill, smart meeting/call avoidance, a real-time 4K Metal breathing engine, and an offline interactive eye-health report, it weaves "blink, look away, stand up" smoothly into your day **without hijacking your flow**.

[![Platform](https://img.shields.io/badge/macOS-13%2B%20Apple%20Silicon-1a73e8)](https://github.com/Zephyr-777/RestReminder)
[![Version](https://img.shields.io/badge/Version-2.0.0-0ea5a0)](https://github.com/Zephyr-777/RestReminder/releases)
[![Language](https://img.shields.io/badge/Swift-SwiftUI%20%2B%20Metal-orange)](https://swift.org)
[![License](https://img.shields.io/badge/License-MIT-34a853)](LICENSE)
[![Dependencies](https://img.shields.io/badge/dependencies-none-34a853)](#)

🌐 **[Landing Page](https://zephyr-777.github.io/RestReminder/)** · 🌏 [中文说明](README.md)

<p align="center">
  <img src="docs/images/dashboard-v2.jpg" alt="RestReminder 2.0 Dashboard (Aurora Teal)" width="46%" />
  &nbsp;&nbsp;
  <img src="docs/images/dashboard-night.jpg" alt="RestReminder 2.0 Night Eye-Care Mode (Amber Night)" width="46%" />
</p>

<p align="center"><sub>Left: SwiftUI Menu Bar Dashboard (Aurora Teal) · Right: Automatic low-blue-light Amber Night mode (22:00–06:00)</sub></p>

---

## What's New in 2.0

1. **Control Center SwiftUI Dashboard + 5-Tab Settings Window**: Left-click the menu bar eye for live dual countdown rings (Micro & Long break), blink rhythm progress, quick actions (`Long Break`, `Micro Break`, `+5m`, `Reset`, `Focus DND`, `Pause`), and a live 24-hour mini sparkline. Right-click for a compact native quick menu.
2. **Non-Activating Pre-Break Pill & Anti-Misclick Grace Period**: 5 seconds before any break (configurable 5 / 10 / 15 / 20s), a frosted glass pill slides gently into the active screen without stealing keyboard focus—snooze (`+2m` / `+5m`), start immediately, or skip cleanly. Micro-breaks include a 2-second typing grace period so mid-sentence keystrokes don't accidentally cancel your break.
3. **Smart Context Avoidance (Smart DND)**: Read-only CoreMediaIO / CoreAudio and fullscreen checks detect active video calls (camera), voice calls (microphone), and fullscreen presentations/movies, automatically deferring overlays until 10 seconds after you finish.
4. **4K Native Metal Breathing Engine + 4 Themes + Night Care**: Hardware-accelerated 60fps procedural breathing lotus synced to 3 breathing cadences (`5.5s Resonant`, `4-4-4-4 Box`, `4-7-8 Relax`) across 4 eye-friendly palettes (`Aurora Teal`, `Forest Mist`, `Amber Night`, `Twilight Indigo`), with automatic Amber Night switching late at night.
5. **Stats v2 Accuracy & Interactive Offline Report**: Fixes continuous-session tracking so early-skipped micro-breaks no longer artificially cap longest streak at 15 min. Generates a self-contained offline HTML dashboard with dark/light theme toggle, date switcher, 7-day weekly digest, and 14-day × 24-hour circadian late-night heatmap.

---

## Screenshots

### Pre-Break Floating Pill (Zero Focus Stealing)
![Pre-break floating pill](docs/images/prebreak-banner.jpg)

### Micro-Break 2.0 (15s Tear-Film Refresh with 4-Step Progress & Anti-Misclick)
![Micro-break 2.0](docs/images/micro-break-v2.jpg)

### Long Break & Real-Time 4K Metal Breathing Engine
<p align="center">
  <img src="docs/images/breath-metal-4k.jpg" alt="4K Metal Breathing Engine - Aurora Teal" width="48%" />
  &nbsp;
  <img src="docs/images/breath-amber-night.jpg" alt="4K Metal Breathing Engine - Amber Night" width="48%" />
</p>

### 5-Section Native Preferences Window
![Settings window](docs/images/settings-v2.jpg)

### Offline Interactive Eye-Health Report (Day Inspector & Circadian Heatmap)
![Interactive daily report](docs/images/report-day.jpg)
![Circadian late-night heatmap](docs/images/report-heatmap.jpg)

---

## Quick Start

Requires **macOS 13+ on Apple Silicon** and Xcode Command Line Tools (`xcode-select --install`). Zero external dependencies—`build.sh` compiles directly with `swiftc`.

```bash
git clone https://github.com/Zephyr-777/RestReminder.git
cd RestReminder
./install.sh
```

---

## Data & Privacy

- **100% local**: Zero network requests, no accounts, no telemetry.
- Plain JSON stats under `~/Library/Application Support/RestReminder/stats/`.
- Smart DND only queries read-only CoreMediaIO / CoreAudio device running flags—never captures audio/video and triggers zero camera/mic permission prompts.

---

## License

[MIT](LICENSE) © 2026 Zephyr
