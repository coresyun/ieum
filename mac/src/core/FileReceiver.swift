import Foundation

/// 받는 일의 지금 모습. 알림이 이것만 보고 그린다.
struct CopyState: Equatable {
    enum Phase: Equatable { case idle, busy, done, failed(CopyFailure), cancelled }
    var phase = Phase.idle, files = 0, total: UInt64 = 0, done: UInt64 = 0
}

enum CopyFailure: Error { case lost, space, read, write
    var text: String {
        switch self {
        case .lost: return "연결이 끊겼어요. 다시 끌어다 놓아 주세요."
        case .space: return "저장할 공간이 부족해요."
        case .read: return "읽을 수 없는 파일이 있어요."
        case .write: return "놓은 곳에 저장할 수 없어요."
        }
    }
}

/// 상대가 끌고 온 파일을 놓은 자리에 저장한다. 있던 파일은 덮어쓰지 않고, 중간에 멈추면 받던 것을 지운다.
final class FileReceiver {
    private final class Job {
        let count: Int
        var asked: [UInt16: (to: URL, done: (CopyFailure?) -> Void)] = [:]
        var finished = 0, total: UInt64 = 0, files = 0, got: UInt64 = 0, acked: UInt64 = 0
        var made: [URL] = []                        // 지금 받는 항목에서 만든 것(멈추면 지운다)
        var file: FileHandle?, url: URL?, left: UInt64 = 0, time: Int64 = 0
        init(_ n: Int) { count = n }
    }

    /// 백그라운드에서 부른다.
    var onChange: ((CopyState) -> Void)?
    private let send: (Msg) -> Void
    private let q = DispatchQueue(label: "ieum.files.receive", qos: .userInitiated)
    private var jobs: [UInt32: Job] = [:]
    private var state = CopyState()

    init(send: @escaping (Msg) -> Void) { self.send = send }

    /// 항목 하나를 to에 받는다. count는 함께 끌고 온 항목 수.
    func get(_ id: UInt32, item: Int, of count: Int, to: URL, done: @escaping (CopyFailure?) -> Void) {
        q.async { [self] in
            let j = jobs[id] ?? Job(count)
            if jobs.isEmpty { state = CopyState(phase: .busy) }
            jobs[id] = j
            j.asked[UInt16(item)] = (to, done)
            send(.fileGet(id: id, item: UInt16(item)))
            report()
        }
    }

    func receive(_ m: Msg) { q.async { self.handle(m) } }

    /// 사용자가 취소함.
    func cancel() {
        q.async { [self] in
            for id in Array(jobs.keys) { send(.dragCancel(id)); end(id, .lost, .cancelled) }
        }
    }

    /// 연결이 끊김.
    func lost() { q.async { [self] in for id in Array(jobs.keys) { end(id, .lost, .failed(.lost)) } } }

    private func handle(_ m: Msg) {
        switch m {
        case .fileTotal(let id, let files, let bytes):
            guard let j = jobs[id] else { return }
            j.files = Int(files); j.total = bytes
            if let dir = j.asked.values.first?.to.deletingLastPathComponent(),
               let free = try? dir.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage, free > 0, UInt64(free) < bytes {
                return fail(id, .space)
            }
            report()
        case .fileItem(let id, let i, let dir, let size, let time, let path):
            guard let j = jobs[id], let a = j.asked[i] else { return }
            guard close(j) else { return fail(id, .read) }
            do { try open(j, a.to, path, dir, size, time) } catch { fail(id, .write) }
        case .fileData(let id, let d):
            guard let j = jobs[id] else { return }
            guard let f = j.file, UInt64(d.count) <= j.left else { return fail(id, .read) }
            do { try f.write(contentsOf: d) } catch { return fail(id, (error as NSError).code == NSFileWriteOutOfSpaceError ? .space : .write) }
            j.left -= UInt64(d.count); j.got += UInt64(d.count)
            if j.got - j.acked >= UInt64(Wire.fileWindow / 4) { ack(id, j); report() }
        case .fileDone(let id, let i, let ok):
            guard let j = jobs[id], let a = j.asked[i] else { return }
            guard close(j), ok else { return fail(id, .read) }
            ack(id, j)
            j.asked[i] = nil; j.finished += 1; j.made = []      // 다 받은 것은 뒤에 멈춰도 남긴다
            a.done(nil)
            report()
            if j.finished == j.count { finish(id) }
            else if j.asked.isEmpty {                // 받는 프로그램이 일부만 달라고 했을 때
                q.asyncAfter(deadline: .now() + 3) { if self.jobs[id] === j, j.asked.isEmpty { self.finish(id) } }
            }
        case .dragCancel(let id): if jobs[id] != nil { end(id, .lost, .failed(.lost)) }
        default: break
        }
    }

    private func ack(_ id: UInt32, _ j: Job) { j.acked = j.got; send(.fileAck(id: id, j.got)) }

    private func open(_ j: Job, _ root: URL, _ path: String, _ dir: Bool, _ size: UInt64, _ time: Int64) throws {
        var url = root
        if !path.isEmpty {
            // 글자가 아니라 유니코드 값으로 나눈다: 뒤의 결합 문자와 합쳐져 한 글자로 보이는 /도 파일 시스템에서는 경로를 나눈다
            let parts = path.unicodeScalars.split(separator: "/", omittingEmptySubsequences: false).map { String(String.UnicodeScalarView($0)) }
            guard parts.allSatisfy(FileName.isSafe) else { throw CopyFailure.write }     // 놓은 자리 밖에 쓰지 못하게
            for p in parts { url.appendPathComponent(p) }
        }
        if dir {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
            if path.isEmpty { j.made.append(url) }
            return
        }
        let fd = Darwin.open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o644)       // 이미 있으면 실패
        guard fd >= 0 else { throw CopyFailure.write }
        if path.isEmpty { j.made.append(url) }
        j.file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        j.url = url; j.left = size; j.time = time
    }

    /// 받던 파일을 닫는다. 덜 왔으면 false.
    private func close(_ j: Job) -> Bool {
        guard let f = j.file else { return true }
        try? f.close(); j.file = nil
        if j.time > 0 { try? FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: Double(j.time) / 1000)], ofItemAtPath: j.url!.path) }
        return j.left == 0
    }

    private func fail(_ id: UInt32, _ why: CopyFailure) { send(.dragCancel(id)); end(id, why, .failed(why)) }

    private func end(_ id: UInt32, _ why: CopyFailure, _ phase: CopyState.Phase) {
        guard let j = jobs.removeValue(forKey: id) else { return }
        _ = close(j)
        for u in j.made { try? FileManager.default.removeItem(at: u) }
        for a in j.asked.values { a.done(why) }
        if phase != .cancelled { Log.write("파일", "받다가 멈춤(\(why))") }
        state.phase = phase
        onChange?(state)
    }

    private func finish(_ id: UInt32) {
        guard let j = jobs.removeValue(forKey: id) else { return }
        Log.write("파일", "\(j.files)개 받음")
        if jobs.isEmpty { state.phase = .done; onChange?(state) } else { report() }
    }

    private func report() {
        state.phase = .busy
        state.files = jobs.values.reduce(0) { $0 + $1.files }
        state.total = jobs.values.reduce(0) { $0 + $1.total }
        state.done = jobs.values.reduce(0) { $0 + $1.got }
        onChange?(state)
    }
}

enum FileName {
    /// 폴더를 벗어나거나 망가뜨리지 않는 이름인지.
    static func isSafe(_ s: String) -> Bool { !s.isEmpty && s != "." && s != ".." && !s.utf8.contains(0x2F) && !s.utf8.contains(0) }
    /// 끌어 놓을 때 맨 위 항목에 쓸 이름. /는 _로 바꾸고, 그래도 놓은 폴더 밖을 가리키면(.. 등) 정해 둔 이름을 쓴다.
    static func top(_ name: String) -> String {
        let n = String(String.UnicodeScalarView(name.unicodeScalars.map { $0 == "/" || $0 == "\0" ? "_" : $0 }))
        return isSafe(n) ? n : "파일"
    }
    /// 함께 끌고 온 항목들이 한 폴더에 놓일 이름. 같은 이름이 겹치면 뒤에 번호를 붙인다(대소문자만 다른 것도 겹친 것으로 본다).
    static func tops(_ names: [String]) -> [String] {
        var used = Set<String>()
        return names.map { name in
            let first = top(name), ext = (first as NSString).pathExtension, stem = (first as NSString).deletingPathExtension
            var n = first, i = 2
            while !used.insert(n.lowercased()).inserted { n = "\(stem) \(i)" + (ext.isEmpty ? "" : ".\(ext)"); i += 1 }
            return n
        }
    }
    /// 같은 이름이 있으면 뒤에 번호를 붙인다.
    static func free(_ url: URL) -> URL {
        var u = url, n = 2
        let ext = url.pathExtension, stem = url.deletingPathExtension().lastPathComponent
        while (try? FileManager.default.attributesOfItem(atPath: u.path)) != nil {
            u = url.deletingLastPathComponent().appendingPathComponent("\(stem) \(n)" + (ext.isEmpty ? "" : ".\(ext)")); n += 1
        }
        return u
    }
}
