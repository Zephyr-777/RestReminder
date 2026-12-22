import Foundation

// MARK: - 调试日志（线程安全 + 自愈句柄 + 自动轮转）
//
// 相比 v1 的改进：
//   1. 串行队列保护，主线程与后台线程写日志均安全。
//   2. 文件在外部被删除/清理后自动检测并重建句柄，不再写入悬空 inode。
//   3. 超过 512KB 自动轮转，保留最近 2000 行。

private final class Logger {
    static let shared = Logger()

    private let queue = DispatchQueue(label: "com.zephyr777.restreminder.logger", qos: .utility)
    private let logPath = Paths.logFile
    private let maxBytes = 512 * 1024
    private let keepLines = 2000

    private var handle: FileHandle?
    private var writeCount = 0

    private init() {
        queue.sync {
            prepareHandle()
        }
    }

    func log(_ message: String) {
        let line = "\(Date()): \(message)\n"
        guard let data = line.data(using: .utf8) else { return }
        queue.async { [weak self] in
            self?.writeData(data)
        }
    }

    private func writeData(_ data: Data) {
        writeCount += 1
        // 每 25 次写入检查一次磁盘文件是否仍在（防止外部清理后继续写悬空 FD）
        if handle == nil || (writeCount % 25 == 0 && !FileManager.default.fileExists(atPath: logPath)) {
            reopenHandle()
        }
        if let h = handle {
            do {
                try h.write(contentsOf: data)
            } catch {
                reopenHandle()
                try? handle?.write(contentsOf: data)
            }
        } else {
            Paths.ensure(Paths.logs)
            try? data.write(to: URL(fileURLWithPath: logPath))
        }
    }

    private func reopenHandle() {
        try? handle?.close()
        handle = nil
        prepareHandle()
    }

    private func prepareHandle() {
        Paths.ensure(Paths.logs)
        rotateIfNeeded()
        if !FileManager.default.fileExists(atPath: logPath) {
            FileManager.default.createFile(atPath: logPath, contents: nil)
        }
        if let h = FileHandle(forWritingAtPath: logPath) {
            _ = try? h.seekToEnd()
            handle = h
        }
    }

    private func rotateIfNeeded() {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: logPath),
              let size = attrs[.size] as? Int,
              size > maxBytes else { return }
        guard let text = try? String(contentsOfFile: logPath, encoding: .utf8) else { return }

        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        let keep = lines.suffix(keepLines).joined(separator: "\n")
        let header = "// --- 日志已轮转（原文件 \(size / 1024) KB，保留最近 \(keepLines) 行）---\n"
        try? (header + keep + "\n").write(toFile: logPath, atomically: true, encoding: .utf8)
    }
}

func logDebug(_ str: String) {
    Logger.shared.log(str)
}
