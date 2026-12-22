import Cocoa
import Foundation
import CoreGraphics
import IOKit
import IOKit.pwr_mgt
import CoreMediaIO
import CoreAudio

// MARK: - Presence Detection
/// 「人是否在电脑前用眼」的判定 + 「当前是否处于不适合打扰的会议/全屏场景」检测。
class PresenceDetector {
    /// Returns the seconds since last user input (keyboard or mouse)
    static func getIdleSeconds() -> Double {
        if let raw = try? String(contentsOfFile: "/tmp/rr_fake_idle", encoding: .utf8),
           let fake = Double(raw.trimmingCharacters(in: .whitespacesAndNewlines)) {
            return fake
        }
        return CGEventSource.secondsSinceLastEventType(
            .combinedSessionState,
            eventType: CGEventType(rawValue: ~UInt32(0))!
        )
    }

    /// 是否有进程持有「阻止显示器休眠」断言（视频播放、演示、会议）。
    static func hasDisplaySleepAssertion() -> Bool {
        var dict: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsStatus(&dict) == kIOReturnSuccess,
              let d = dict?.takeRetainedValue() as? [String: Int] else { return false }
        return (d["PreventUserIdleDisplaySleep"] ?? 0) > 0
    }

    /// 显示器是否已休眠。
    static func isDisplayAsleep() -> Bool {
        return CGDisplayIsAsleep(CGMainDisplayID()) != 0
    }

    /// 屏幕锁定 / 已切走控制台（快速用户切换）。
    static func isScreenLocked() -> Bool {
        guard let d = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        if (d["CGSSessionScreenIsLocked"] as? Bool) == true { return true }
        if let onConsole = d["kCGSSessionOnConsoleKey"] as? Bool, !onConsole { return true }
        return false
    }
}

enum Presence: Equatable {
    /// 在用眼（含正常操作间隔内的思考、阅读）
    case focusing
    /// 屏幕上有内容在播放（视频 / 演示 / 会议），仍按用眼计时
    case watching
    /// 判定离开，暂停计时
    case away(reason: AwayReason)

    enum AwayReason: String {
        case screenOff = "屏幕已熄灭"
        case locked = "屏幕已锁定"
        case noInput = "长时间无操作"
        case rested = "已自主休息"
    }
}

// MARK: - Smart Do-Not-Disturb / Context Detection
/// 检测用户是否正在视频会议、语音通话或沉浸式全屏演示/观影，
/// 避免在这些高打扰成本场景突然弹出全屏遮罩。
/// 全部使用只读硬件/窗口属性查询，不会触发摄像头或麦克风权限弹窗。
enum SmartDNDReason: Equatable {
    case cameraActive
    case micActive
    case fullscreenApp(String)
    case manualFocus
    case debugInjected(String)

    var label: String {
        switch self {
        case .cameraActive:          return "摄像头使用中"
        case .micActive:             return "麦克风通话中"
        case .fullscreenApp(let n):  return "全屏中（\(n)）"
        case .manualFocus:           return "手动专注免打扰"
        case .debugInjected(let s):  return s
        }
    }

    var shortBadge: String {
        switch self {
        case .cameraActive:          return "视频会议避让"
        case .micActive:             return "语音通话避让"
        case .fullscreenApp:         return "全屏避让"
        case .manualFocus:           return "专注免打扰"
        case .debugInjected(let s):  return s
        }
    }
}

struct SmartContextSnapshot: Equatable {
    var cameraActive: Bool = false
    var micActive: Bool = false
    var fullscreenAppName: String? = nil
    var debugDND: String? = nil

    func activeReason(avoidCamera: Bool, avoidMic: Bool, avoidFullscreen: Bool) -> SmartDNDReason? {
        if let dbg = debugDND, !dbg.isEmpty {
            return .debugInjected(dbg)
        }
        if avoidCamera && cameraActive {
            return .cameraActive
        }
        if avoidMic && micActive {
            return .micActive
        }
        if avoidFullscreen, let app = fullscreenAppName {
            return .fullscreenApp(app)
        }
        return nil
    }
}

final class SmartContextDetector {

    /// 常见全屏编辑器/浏览器通常不需要自动屏蔽微休息，仅对典型会议/演示/影音/录屏全屏避让，
    /// 或者当目标应用独占整屏且盖住菜单栏时避让（排除桌面外壳与常见编码工具）。
    private static let alwaysFullscreenExemptBundleIDs: Set<String> = [
        "com.apple.finder",
        "com.apple.dock",
        "com.zephyr777.restreminder",
        "com.microsoft.VSCode",
        "com.todesktop.230313mzl4w4u92",   // Cursor
        "com.apple.Terminal",
        "com.googlecode.iterm2",
        "dev.warp.Warp-Stable",
        "com.mitchellh.ghostty",
        "md.obsidian"
    ]

    private static let presentationOrMeetingBundleIDs: Set<String> = [
        "com.apple.iWork.Keynote",
        "com.microsoft.Powerpoint",
        "us.zoom.xos",
        "com.tencent.meeting",
        "com.tencent.xinWeChat",
        "com.electron.lark",
        "com.bytedance.feishu",
        "com.microsoft.teams2",
        "com.apple.FaceTime",
        "com.obsproject.obs-studio",
        "com.colliderli.iina",
        "org.videolan.vlc",
        "com.apple.QuickTimePlayerX"
    ]

    static func sample() -> SmartContextSnapshot {
        var snap = SmartContextSnapshot()

        // 调试注入：`echo "视频会议中" > /tmp/rr_fake_dnd`
        if let raw = try? String(contentsOfFile: "/tmp/rr_fake_dnd", encoding: .utf8) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                snap.debugDND = trimmed
            }
        }

        snap.cameraActive = isCameraRunningSomewhere()
        snap.micActive = isMicrophoneRunningSomewhere()
        snap.fullscreenAppName = detectImmersiveFullscreenApp()
        return snap
    }

    // MARK: 摄像头占用检测（CoreMediaIO 只读查询）

    static func isCameraRunningSomewhere() -> Bool {
        var propAddr = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain)
        )

        var dataSize: UInt32 = 0
        var dataUsed: UInt32 = 0
        let statusSize = CMIOObjectGetPropertyDataSize(
            CMIOObjectID(kCMIOObjectSystemObject),
            &propAddr,
            0,
            nil,
            &dataSize
        )
        guard statusSize == kCMIOHardwareNoError, dataSize > 0 else { return false }

        let count = Int(dataSize) / MemoryLayout<CMIODeviceID>.size
        var devices = [CMIODeviceID](repeating: 0, count: count)
        let statusData = CMIOObjectGetPropertyData(
            CMIOObjectID(kCMIOObjectSystemObject),
            &propAddr,
            0,
            nil,
            dataSize,
            &dataUsed,
            &devices
        )
        guard statusData == kCMIOHardwareNoError else { return false }

        var runAddr = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain)
        )

        for dev in devices {
            var isRunning: UInt32 = 0
            var used: UInt32 = 0
            let s = CMIOObjectGetPropertyData(
                dev,
                &runAddr,
                0,
                nil,
                UInt32(MemoryLayout<UInt32>.size),
                &used,
                &isRunning
            )
            if s == kCMIOHardwareNoError && isRunning != 0 {
                return true
            }
        }
        return false
    }

    // MARK: 麦克风占用检测（CoreAudio 只读查询）

    static func isMicrophoneRunningSomewhere() -> Bool {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &dataSize) == noErr,
              dataSize > 0 else { return false }

        let count = Int(dataSize) / MemoryLayout<AudioDeviceID>.size
        var devices = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &dataSize, &devices) == noErr else {
            return false
        }

        var inputStreamsAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams,
            mScope: kAudioObjectPropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        var runningAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
            mScope: kAudioObjectPropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )

        for dev in devices {
            var streamSize: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(dev, &inputStreamsAddr, 0, nil, &streamSize) == noErr,
                  streamSize > 0 else { continue }

            var running: UInt32 = 0
            var runSize = UInt32(MemoryLayout<UInt32>.size)
            if AudioObjectGetPropertyData(dev, &runningAddr, 0, nil, &runSize, &running) == noErr,
               running != 0 {
                return true
            }
        }
        return false
    }

    // MARK: 全屏演示 / 沉浸影音检测

    /// 判断前台应用是否正处于无菜单栏的沉浸全屏（如 Keynote 播放、视频全屏、游戏等）。
    static func detectImmersiveFullscreenApp() -> String? {
        guard let front = NSWorkspace.shared.frontmostApplication else { return nil }
        let bid = front.bundleIdentifier ?? ""
        if alwaysFullscreenExemptBundleIDs.contains(bid) { return nil }

        let pid = front.processIdentifier
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }

        let screens = NSScreen.screens
        guard !screens.isEmpty else { return nil }

        for win in list {
            guard let ownerPID = win[kCGWindowOwnerPID as String] as? pid_t,
                  ownerPID == pid,
                  let layer = win[kCGWindowLayer as String] as? Int,
                  layer >= 0,
                  let boundsDict = win[kCGWindowBounds as String] as? [String: Any],
                  let w = boundsDict["Width"] as? CGFloat,
                  let h = boundsDict["Height"] as? CGFloat else {
                continue
            }

            // 匹配任意一块屏幕的完整尺寸（说明进入了原生全屏或覆盖全屏演示）
            for screen in screens {
                let sw = screen.frame.width
                let sh = screen.frame.height
                if abs(w - sw) <= 2 && abs(h - sh) <= 2 {
                    // 对于视频/会议/演示类应用，或系统正在持有防熄屏断言的全屏窗口，认定为沉浸全屏
                    if presentationOrMeetingBundleIDs.contains(bid) || PresenceDetector.hasDisplaySleepAssertion() {
                        return front.localizedName ?? "全屏应用"
                    }
                }
            }
        }
        return nil
    }
}
