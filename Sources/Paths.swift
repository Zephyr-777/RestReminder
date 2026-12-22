import Foundation

// MARK: - 目录约定
//
// 程序自己产生的所有数据都落在 macOS 的标准位置，源码目录里一个字都不写。
//
// 目录结构：
//   ~/Library/Application Support/RestReminder/
//     bin/RestReminder               常驻可执行文件（LaunchAgent 与启动器使用）
//     rest-loop.mp4                  经典循环影片（Metal 不可用或用户切换时的回退素材）
//     stats/YYYY-MM-DD.json          每秒记账的原始数据（v1/v2 兼容）
//     screentime/YYYY-MM-DD.json     从 knowledgeC.db 读出的 Apple 屏幕使用时间
//     reports/YYYY-MM-DD.html        生成的交互式用眼播报
//     tools/{daily_report,screentime}.py   由 install.sh 安装
//   ~/Library/Logs/RestReminder/debug.log
enum Paths {

    /// `~/Library/Application Support/RestReminder`
    static let support: String = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory,
                                           in: .userDomainMask).first
        let url = (base ?? URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support"))
            .appendingPathComponent("RestReminder", isDirectory: true)
        return url.path
    }()

    /// `~/Library/Logs/RestReminder`
    static let logs: String = {
        let base = FileManager.default.urls(for: .libraryDirectory,
                                           in: .userDomainMask).first
        let url = (base ?? URL(fileURLWithPath: NSHomeDirectory() + "/Library"))
            .appendingPathComponent("Logs", isDirectory: true)
            .appendingPathComponent("RestReminder", isDirectory: true)
        return url.path
    }()

    static var binDir: String { support + "/bin" }
    static var binExecutable: String { binDir + "/RestReminder" }
    static var statsDir: String { support + "/stats" }
    static var screentimeDir: String { support + "/screentime" }
    static var reportsDir: String { support + "/reports" }
    /// 播报脚本的安装位置（由 install.sh 从 tools/ 拷过来）
    static var toolsDir: String { support + "/tools" }
    static var logFile: String { logs + "/debug.log" }

    /// 需要时创建目录。失败不致命，调用方自己决定要不要记日志。
    @discardableResult
    static func ensure(_ dir: String) -> Bool {
        (try? FileManager.default.createDirectory(atPath: dir,
                                                 withIntermediateDirectories: true)) != nil
    }
}
