import Foundation

/// 기록 파일. 누른 키·마우스 위치·복사한 내용은 절대 넘기지 않는다.
enum Log {
    static let limit = 1_048_576
    private static let lock = NSLock()
    private static var dir: URL?
    private static let stamp: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        f.timeZone = .current
        return f
    }()

    static func start(dir: URL) {
        lock.lock(); defer { lock.unlock() }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.dir = dir
    }

    static func write(_ event: String, _ detail: String = "") {
        lock.lock(); defer { lock.unlock() }
        guard let dir else { return }
        let clean = detail.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " ")
        let line = Data("\(stamp.string(from: Date()))\t\(event)\t\(clean)\n".utf8)
        let file = dir.appendingPathComponent("log.txt")
        let fm = FileManager.default
        let size = ((try? fm.attributesOfItem(atPath: file.path))?[.size] as? NSNumber)?.intValue ?? 0
        if size > 0, size + line.count >= limit {
            let old = dir.appendingPathComponent("log.old.txt")
            try? fm.removeItem(at: old)
            try? fm.moveItem(at: file, to: old)
        }
        if let h = try? FileHandle(forWritingTo: file) {
            defer { try? h.close() }
            _ = try? h.seekToEnd()
            try? h.write(contentsOf: line)
        } else {
            try? line.write(to: file)
        }
    }
}
