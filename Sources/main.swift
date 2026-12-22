import Cocoa
import Foundation

// MARK: - Main Entry Point (RestReminder 2.0)
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)

logDebug("启动参数: \(CommandLine.arguments)")

let previewFlagPath = "/tmp/rr_preview.flag"
let previewMicroFlagPath = "/tmp/rr_preview_micro.flag"
let previewBannerFlagPath = "/tmp/rr_preview_banner.flag"
let sleepTestFlagPath = "/tmp/rr_sleeptest.flag"

if FileManager.default.fileExists(atPath: previewMicroFlagPath) {
    try? FileManager.default.removeItem(atPath: previewMicroFlagPath)
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
        delegate.presentMicroBreakOverlay(isPreview: true)
    }
} else if FileManager.default.fileExists(atPath: previewBannerFlagPath) {
    try? FileManager.default.removeItem(atPath: previewBannerFlagPath)
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
        delegate.presentPreBreakBanner(kind: .micro, preview: true)
    }
} else if FileManager.default.fileExists(atPath: sleepTestFlagPath) {
    try? FileManager.default.removeItem(atPath: sleepTestFlagPath)
    logDebug("进入熄屏自测：走完整流程（含熄屏）")
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
        delegate.presentSleepOverlay(forceSleep: true)
    }
} else if FileManager.default.fileExists(atPath: previewFlagPath) {
    try? FileManager.default.removeItem(atPath: previewFlagPath)
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
        delegate.presentSleepOverlay(forceSleep: false)
    }
}

app.run()
