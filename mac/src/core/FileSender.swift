import Foundation

/// 끌고 넘어간 파일을 상대가 놓은 뒤 달라는 순서대로 보낸다. 파일 이름은 기록에 남기지 않는다.
final class FileSender {
    private final class Offer {
        let urls: [URL]
        var asked = Set<UInt16>(), left: Int, sent: UInt64 = 0, acked: UInt64 = 0, dead = false
        var lists: [[Entry]]?
        init(_ u: [URL]) { urls = u; left = u.count }
    }
    private struct Entry { var url: URL, path: String, dir: Bool, size: UInt64, time: Int64 }

    private let send: (Msg) -> Void
    private let q = DispatchQueue(label: "ieum.files.send", qos: .userInitiated)
    private let lock = NSCondition()                // 아래 둘과 Offer 안의 값을 지킨다
    private var offers: [UInt32: Offer] = [:]

    init(send: @escaping (Msg) -> Void) { self.send = send }

    /// 끌고 넘어갈 파일을 정한다. 한 번에 알릴 수 없을 만큼 많으면 nil.
    func offer(_ urls: [URL]) -> Msg? {
        let real = urls.map { $0.resolvingSymlinksInPath() }
        let items = zip(urls, real).map { u, r in
            DragItem(name: u.lastPathComponent.precomposedStringWithCanonicalMapping, dir: (try? r.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false)
        }
        guard !items.isEmpty, items.count <= Int(UInt16.max), items.reduce(0, { $0 + $1.name.utf8.count + 3 }) < Wire.maxClip else { return nil }
        let id = UInt32.random(in: 1 ... .max)
        lock.withLock {
            offers = offers.filter { !$0.value.asked.isEmpty }
            offers[id] = Offer(real)
        }
        return .dragOffer(id: id, items: items)
    }

    func receive(_ m: Msg) {
        switch m {
        case .fileGet(let id, let i):
            let o: Offer? = lock.withLock {
                guard let o = offers[id], Int(i) < o.urls.count, o.asked.insert(i).inserted else { return nil }
                return o
            }
            guard let o else { return send(.fileDone(id: id, item: i, ok: false)) }
            q.async { self.run(id, o, i) }
        case .fileAck(let id, let n):
            lock.withLock { if let o = offers[id] { o.acked = max(o.acked, min(n, o.sent)); lock.broadcast() } }
        case .dragCancel(let id): drop(id)
        default: break
        }
    }

    /// 연결이 끊김.
    func stop() { lock.withLock { offers.values.forEach { $0.dead = true }; offers = [:]; lock.broadcast() } }

    private func drop(_ id: UInt32) { lock.withLock { offers.removeValue(forKey: id)?.dead = true; lock.broadcast() } }

    private func run(_ id: UInt32, _ o: Offer, _ i: UInt16) {
        if o.lists == nil {
            let l = o.urls.map(Self.list)
            o.lists = l
            let files = l.joined().filter { !$0.dir }
            send(.fileTotal(id: id, files: UInt32(clamping: files.count), bytes: files.reduce(0) { $0 + $1.size }))
        }
        var ok = !o.lists![Int(i)].isEmpty
        for e in o.lists![Int(i)] where ok {
            guard !lock.withLock({ o.dead }) else { return }
            send(.fileItem(id: id, item: i, dir: e.dir, size: e.size, time: e.time, path: e.path))
            if !e.dir { ok = copy(id, o, e) }
        }
        guard !lock.withLock({ o.dead }) else { return }
        if !ok { Log.write("파일", "읽지 못한 파일이 있어 멈춤") }
        send(.fileDone(id: id, item: i, ok: ok))
        lock.withLock { o.left -= 1; if o.left == 0 { offers[id] = nil } }
    }

    /// 처음에 알린 크기만큼 정확히 보낸다. 모자라면 false.
    private func copy(_ id: UInt32, _ o: Offer, _ e: Entry) -> Bool {
        guard let h = try? FileHandle(forReadingFrom: e.url) else { return false }
        defer { try? h.close() }
        var left = e.size
        while left > 0 {
            guard let d = autoreleasepool(invoking: { try? h.read(upToCount: Int(min(left, UInt64(Wire.fileChunk)))) }), !d.isEmpty else { return false }
            left -= UInt64(d.count)
            let alive: Bool = lock.withLock {
                while !o.dead, o.sent + UInt64(d.count) > o.acked + UInt64(Wire.fileWindow) { lock.wait() }
                o.sent += UInt64(d.count)
                return !o.dead
            }
            guard alive else { return false }
            send(.fileData(id: id, d))
        }
        return true
    }

    /// 항목 하나에 든 것 전부. 링크는 엉뚱한 곳까지 따라가지 않게 뺀다. 읽을 수 없으면 빈 목록.
    private static func list(_ root: URL) -> [Entry] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        func entry(_ u: URL, _ path: String) -> Entry? {
            guard let v = try? u.resourceValues(forKeys: keys), v.isDirectory == true || v.isRegularFile == true else { return nil }
            let dir = v.isDirectory == true
            return Entry(url: u, path: path, dir: dir, size: dir ? 0 : UInt64(v.fileSize ?? 0), time: Int64((v.contentModificationDate?.timeIntervalSince1970 ?? 0) * 1000))
        }
        guard let first = entry(root, "") else { return [] }
        guard first.dir else { return [first] }
        var out = [first], broken = false
        let all = FileManager.default.enumerator(at: root, includingPropertiesForKeys: Array(keys), options: []) { _, _ in broken = true; return false }
        while let u = all?.nextObject() as? URL {
            if u.lastPathComponent == ".DS_Store" { continue }
            let path = u.pathComponents.suffix(all!.level).joined(separator: "/").precomposedStringWithCanonicalMapping
            if let e = entry(u, path) { out.append(e) }
        }
        return all == nil || broken ? [] : out
    }
}
