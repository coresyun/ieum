import CryptoKit
import Foundation

private func write(_ u: URL, _ d: Data) { try! d.write(to: u) }
private func noise(_ n: Int, _ seed: UInt8) -> Data { var d = Data(count: n); d.withUnsafeMutableBytes { p in var x = UInt32(seed) &* 2654435761 | 1; for i in 0..<n { x ^= x << 13; x ^= x >> 17; x ^= x << 5; p[i] = UInt8(truncatingIfNeeded: x) } }; return d }
private func same(_ a: URL, _ b: URL) -> Bool { FileManager.default.contentsEqual(atPath: a.path, andPath: b.path) }
private func names(_ u: URL) -> [String] { ((try? FileManager.default.subpathsOfDirectory(atPath: u.path)) ?? []).map(\.precomposedStringWithCanonicalMapping).sorted() }

/// 여러 모양의 파일이 든 폴더. (끌 항목들, 파일 수, 전체 크기)
private func sample(_ big: Int) -> (dir: URL, items: [URL], bytes: Int) {
    let d = tempDir(), f = d.appendingPathComponent("작업 폴더")
    try! FileManager.default.createDirectory(at: f.appendingPathComponent("하위/빈 폴더"), withIntermediateDirectories: true)
    write(f.appendingPathComponent("하위/메모.txt".decomposedStringWithCanonicalMapping), Data("안녕하세요".utf8))
    write(f.appendingPathComponent("빈 파일"), Data())
    write(f.appendingPathComponent("딱맞음.bin"), noise(Wire.fileChunk * 2, 3))
    write(f.appendingPathComponent(".DS_Store"), Data([1]))
    try! FileManager.default.createSymbolicLink(at: f.appendingPathComponent("링크"), withDestinationURL: URL(fileURLWithPath: "/etc"))
    write(d.appendingPathComponent("기획안.pdf"), noise(big, 7))
    try! FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_600_000_000)], ofItemAtPath: d.appendingPathComponent("기획안.pdf").path)
    return (d, [f, d.appendingPathComponent("기획안.pdf")], 15 + Wire.fileChunk * 2 + big)
}

private final class Bridge {
    let sender: FileSender, receiver: FileReceiver
    private let lock = NSLock()
    private var states_: [CopyState] = [], offers_: [(UInt32, [DragItem])] = []
    var states: [CopyState] { lock.withLock { states_ } }
    var offers: [(UInt32, [DragItem])] { lock.withLock { offers_ } }
    init(_ m: MacSide) {
        let link = m.link
        sender = FileSender { link.send($0) }; receiver = FileReceiver { link.send($0) }
        receiver.onChange = { [unowned self] s in lock.withLock { states_.append(s) } }
        link.onFile = { [unowned self] m in
            sender.receive(m); receiver.receive(m)
            if case .dragOffer(let id, let items) = m { lock.withLock { offers_.append((id, items)) } }
        }
    }
}

func fileTests() {
    Log.start(dir: tempDir())
    let m = MacSide(port: 48131), data = tempDir()
    paired(m, data).end()
    check(waitFor(4) { !m.connected } != nil, "ready for the next one")

    // 맥 → 윈도우
    let b = Bridge(m), src = sample(60_000_000), take = tempDir()
    var p = Probe.peer(m, data, ["--take", take.path])
    check(waitFor(8) { m.connected } != nil, "windows side for files")
    let offer = b.sender.offer(src.items)!
    if case .dragOffer(_, let items) = offer { check(items == [DragItem(name: "작업 폴더", dir: true), DragItem(name: "기획안.pdf", dir: false)], "offer lists what is dragged: \(items)") }
    let t0 = Date()
    m.link.send(offer)
    // 보내는 동안에도 마우스가 밀리지 않는지: 마우스를 섞어 보내고 핑으로 확인하는 대신 끝까지 연결이 살아 있는지 본다
    check(waitFor(20) { p.has("TOOK ") } != nil, "mac to windows finishes: \(p.out.suffix(300))")
    print("맥→윈도우 60MB \(String(format: "%.2f", Date().timeIntervalSince(t0)))초")
    check(p.has("TOOK True") && p.has("COPY Done 4 \(src.bytes)/\(src.bytes)"), "counts: \(p.out.suffix(200))")
    let got = p.out.components(separatedBy: "TOOK True ").last!.components(separatedBy: "\n")[0].components(separatedBy: "|").map { URL(fileURLWithPath: $0) }
    check(got.count == 2 && same(got[1], src.items[1]), "file is the same")
    check(names(got[0]) == ["딱맞음.bin", "빈 파일", "하위", "하위/메모.txt", "하위/빈 폴더"], "folder is the same: \(names(got[0]))")
    let raw = (try? FileManager.default.contentsOfDirectory(atPath: got[0].appendingPathComponent("하위").path)) ?? []
    check(raw.contains { $0.unicodeScalars.count == 6 && $0.hasSuffix(".txt") }, "korean names are joined, not split: \(raw)")
    check((try? FileManager.default.attributesOfItem(atPath: got[1].path)[.modificationDate] as? Date)?.timeIntervalSince1970 == 1_600_000_000, "modified time kept")

    // 받는 쪽이 취소
    p.end(); check(waitFor(4) { !m.connected } != nil, "drop")
    p = Probe.peer(m, data, ["--take", take.path, "--cancel-soon"])
    check(waitFor(8) { m.connected } != nil, "again")
    let huge = sample(400_000_000)
    m.link.send(b.sender.offer(huge.items)!)
    check(waitFor(10) { p.has("COPY Cancelled") } != nil, "cancel on windows: \(p.out.suffix(200))")
    p.end()
    try? FileManager.default.removeItem(at: huge.dir)

    // 윈도우 → 맥
    check(waitFor(4) { !m.connected } != nil, "drop 2")
    p = Probe.peer(m, data, ["--give", src.items.map(\.path).joined(separator: "|")])
    check(waitFor(8) { m.connected } != nil, "windows gives")
    m.link.send(.canFiles)
    check(waitFor(5) { b.offers.count == 1 } != nil, "offer from windows")
    guard let (id, items) = b.offers.first else { return p.end() }
    check(items.map(\.dir) == [true, false], "items from windows \(items)")
    let to = tempDir()
    var results: [CopyFailure?] = []
    let t1 = Date()
    // 한 항목을 먼저, 다른 항목은 조금 뒤에 달라고 한다(Finder가 하듯이)
    b.receiver.get(id, item: 1, of: 2, to: to.appendingPathComponent("기획안.pdf")) { e in DispatchQueue.main.async { results.append(e) } }
    b.receiver.get(id, item: 0, of: 2, to: to.appendingPathComponent("받은 폴더")) { e in DispatchQueue.main.async { results.append(e) } }
    check(waitFor(20) { results.count == 2 } != nil && results.allSatisfy { $0 == nil }, "windows to mac finishes: \(results)")
    print("윈도우→맥 60MB \(String(format: "%.2f", Date().timeIntervalSince(t1)))초")
    check(same(to.appendingPathComponent("기획안.pdf"), src.items[1]), "file back is the same")
    check(names(to.appendingPathComponent("받은 폴더")).filter { $0 != ".DS_Store" } == ["딱맞음.bin", "빈 파일", "하위", "하위/메모.txt", "하위/빈 폴더"], "folder back: \(names(to.appendingPathComponent("받은 폴더")))")
    check(waitFor(2) { b.states.last?.phase == .done } != nil && b.states.last?.files == 5, "done state \(String(describing: b.states.last))")
    p.end(); m.link.stop()

    // 이미 있는 파일은 덮어쓰지 않고, 폴더 밖으로 나가지 못한다
    let r = FileReceiver { _ in }, d = tempDir(), keep = d.appendingPathComponent("있던 것.txt")
    write(keep, Data("원본".utf8))
    var out: [CopyFailure?] = []
    r.get(1, item: 0, of: 1, to: keep) { e in DispatchQueue.main.async { out.append(e) } }
    r.receive(.fileItem(id: 1, item: 0, dir: false, size: 1, time: 0, path: "")); r.receive(.fileData(id: 1, Data([1])))
    check(waitFor(2) { out.count == 1 } != nil && out[0] == .write && (try? String(contentsOf: keep, encoding: .utf8)) == "원본", "never overwrites \(out)")
    check(FileName.free(keep).lastPathComponent == "있던 것 2.txt", "free name")
    for (n, path) in ["../밖.txt", "a/../../밖.txt", "/밖.txt", "a//b"].enumerated() {
        let id = UInt32(n + 10)
        r.get(id, item: 0, of: 1, to: d.appendingPathComponent("폴더\(n)")) { e in DispatchQueue.main.async { out.append(e) } }
        r.receive(.fileItem(id: id, item: 0, dir: true, size: 0, time: 0, path: "")); r.receive(.fileItem(id: id, item: 0, dir: false, size: 1, time: 0, path: path))
        check(waitFor(2) { out.count == n + 2 } != nil && out.last! == .write, "bad path refused \(path)")
    }
    check(names(d) == ["있던 것.txt"], "nothing left behind: \(names(d))")

    // 뒤에 붙는 글자와 합쳐져 한 글자로 보이는 /도 경로를 나누는 /다: 이름 검사와 실제로 파일을 만드는 쪽이 다르게 읽으면 안 된다
    check(!FileName.isSafe("a/\u{301}b"), "slash joined with a combining mark is still a slash")
    check(FileName.isSafe("보고서 1.txt") && FileName.isSafe("e\u{301}.txt") && !FileName.isSafe("..") && !FileName.isSafe(""), "ordinary names pass, dots and empty do not")
    out = []
    r.get(30, item: 0, of: 1, to: d.appendingPathComponent("폴더")) { e in DispatchQueue.main.async { out.append(e) } }
    r.receive(.fileItem(id: 30, item: 0, dir: true, size: 0, time: 0, path: ""))
    r.receive(.fileItem(id: 30, item: 0, dir: false, size: 1, time: 0, path: "../\u{301}밖.txt"))       // 글자로 나누면 한 덩이라 ..로 안 보인다
    check(waitFor(2) { out.count == 1 } != nil && out.last! == .write, "dot-dot before a hidden slash is refused: \(out)")
    check(names(d) == ["있던 것.txt"], "nothing written outside the folder: \(names(d))")

    // 맨 위 항목 이름: 받는 폴더 밖을 가리키는 이름은 쓰지 않는다
    check(FileName.tops(["a.txt", "A.txt", "a.txt", "b", "b", ".."]) == ["a.txt", "A 2.txt", "a 3.txt", "b", "b 2", "파일"], "names dropped together do not collide")
    check(FileName.top("..") == "파일" && FileName.top(".") == "파일" && FileName.top("") == "파일", "top-level name cannot be dots or empty")
    check(FileName.top("a/b") == "a_b" && FileName.top("a/\u{301}b") == "a_\u{301}b" && FileName.top("보고서.txt") == "보고서.txt", "top-level name keeps ordinary names and replaces slashes")
}

/// 도중에 끊기면 받던 것을 지우고 알린다.
func fileLostTests() {
    Log.start(dir: tempDir())
    let m = MacSide(port: 48132), data = tempDir()
    paired(m, data).end()
    check(waitFor(4) { !m.connected } != nil, "ready")
    let b = Bridge(m), src = sample(500_000_000), to = tempDir()
    let p = Probe.peer(m, data, ["--give", src.items.map(\.path).joined(separator: "|")])
    check(waitFor(8) { m.connected } != nil, "windows gives")
    m.link.onState = { [unowned m] s in m.states.append(s); if case .disconnected = s { b.sender.stop(); b.receiver.lost() } }
    m.link.send(.canFiles)
    check(waitFor(5) { b.offers.count == 1 } != nil, "offer")
    var out: [CopyFailure?] = []
    let id = b.offers[0].0
    b.receiver.get(id, item: 1, of: 2, to: to.appendingPathComponent("기획안.pdf")) { e in DispatchQueue.main.async { out.append(e) } }
    check(waitFor(5) { (b.states.last?.done ?? 0) > 1_000_000 } != nil, "copying")
    p.end()
    check(waitFor(5) { out.count == 1 } != nil && out[0] == .lost, "ends when cut off \(out)")
    check(b.states.last?.phase == .failed(.lost) && names(to).isEmpty, "partial file removed: \(names(to))")

    // 맥에서 취소
    let q = Probe.peer(m, data, ["--give", src.items[1].path])
    check(waitFor(8) { m.connected } != nil, "again"); m.link.send(.canFiles)
    check(waitFor(5) { b.offers.count == 2 } != nil, "offer 2")
    b.receiver.get(b.offers[1].0, item: 0, of: 1, to: to.appendingPathComponent("a.pdf")) { e in DispatchQueue.main.async { out.append(e) } }
    check(waitFor(5) { (b.states.last?.done ?? 0) > 1_000_000 && b.states.last?.phase == .busy } != nil, "copying 2")
    b.receiver.cancel()
    check(waitFor(3) { out.count == 2 } != nil && b.states.last?.phase == .cancelled && names(to).isEmpty, "cancel on mac")
    check(m.connected, "still connected after cancel")
    q.end(); m.link.stop()
    try? FileManager.default.removeItem(at: src.dir)
}
