import Foundation

/// 조건이 맞을 때까지 메인 루프를 돌리며 기다린다. 걸린 시간을 돌려주고, 못 맞추면 nil.
@discardableResult
func waitFor(_ seconds: Double, _ cond: () -> Bool) -> Double? {
    let t0 = Date()
    while Date().timeIntervalSince(t0) < seconds {
        if cond() { return Date().timeIntervalSince(t0) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
    }
    return cond() ? seconds : nil
}

/// 윈도우 역할을 하는 C# 프로그램.
final class Probe {
    let p = Process()
    private let lock = NSLock()
    private var buffer = ""
    var out: String { lock.lock(); defer { lock.unlock() }; return buffer }
    init(_ args: [String]) {
        p.executableURL = URL(fileURLWithPath: NSHomeDirectory() + "/.dotnet/dotnet")
        p.arguments = ["windows/Ieum.Probe/bin/Debug/net10.0/Ieum.Probe.dll"] + args
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = pipe
        pipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil; return }     // 끝난 뒤에도 계속 불려 헛도는 것을 막음
            let s = String(decoding: d, as: UTF8.self)
            guard let self else { return }
            self.lock.lock(); self.buffer += s; self.lock.unlock()
        }
        try! p.run()
    }
    static func peer(_ m: MacSide, _ data: URL, _ extra: [String] = []) -> Probe {
        Probe(["peer", "--host", "127.0.0.1", "--port", "\(m.port)", "--data", data.path] + extra)
    }
    func has(_ s: String) -> Bool { out.contains(s) }
    var code: String? { out.range(of: "PAIRCODE ").map { String(out[$0.upperBound...].prefix(6)) } }
    func signal(_ s: Int32) { kill(p.processIdentifier, s) }
    func end() { if p.isRunning { signal(SIGKILL); p.waitUntilExit() } }
}

final class MacSide {
    let dir = tempDir()
    let port: UInt16
    let link: Link
    let store: PeerStore
    var states: [LinkState] = []
    var msgs: [Msg] = []
    var raw = Data()
    var codes: [String] = []
    var answer: Bool? = true
    var ended = 0
    init(port: UInt16) {
        self.port = port
        store = PeerStore(file: dir.appendingPathComponent("peer.json"))
        link = Link(identity: try! .loadOrCreate(at: dir.appendingPathComponent("identity.key")), peers: store,
                    name: "test-mac", tcpPort: port, udpPort: port)
        link.onState = { [unowned self] in states.append($0) }
        link.onMsg = { [unowned self] in msgs.append($0) }
        link.onRawBytes = { [unowned self] in raw.append($0) }
        link.onPairEnded = { [unowned self] in ended += 1 }
        link.onPairCode = { [unowned self] code, reply in codes.append(code); if let a = answer { reply(a) } }
        link.start()
    }
    var connected: Bool { if case .connected = states.last { return true }; return false }
    var lastReason: String? { if case .disconnected(let r) = states.last { return r }; return nil }
}

func startLog() -> URL { let d = tempDir(); Log.start(dir: d); return d.appendingPathComponent("log.txt") }
private func logText(_ f: URL) -> String { (try? String(contentsOf: f, encoding: .utf8)) ?? "" }

/// 처음 연결을 끝낸 상태로 만든다.
func paired(_ m: MacSide, _ data: URL) -> Probe {
    m.link.openPairing()
    let p = Probe.peer(m, data, ["--pair", "yes"])
    check(waitFor(10) { m.connected && p.has("STATE connected") } != nil, "pair setup on \(m.port): \(m.states) \(p.out)")
    return p
}

/// 숫자를 보기도 전에 끊는 가짜 윈도우: 새 기기 첫 인사만 보내고, 맥이 보낸 답의 길이를 돌려준다(답이 없으면 -1).
/// 받아 주면 맥의 임시 열쇠가 든 긴 답(100바이트 넘음)이, 거절하면 짧은 끊음 알림이 온다.
func abortedPairHello(port: UInt16) -> Int {
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    defer { Darwin.close(fd) }
    var tv = timeval(tv_sec: 3, tv_usec: 0)
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    var a = sockaddr_in()
    a.sin_len = UInt8(MemoryLayout<sockaddr_in>.size); a.sin_family = sa_family_t(AF_INET); a.sin_port = port.bigEndian; a.sin_addr.s_addr = inet_addr("127.0.0.1")
    let ok = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
    guard ok == 0 else { return -1 }
    let body = Data("IEUM".utf8) + Data([Wire.version, 1]) + randomBytes(16) + randomBytes(32)
    let frame = le(UInt32(body.count)) + body
    guard frame.withUnsafeBytes({ send(fd, $0.baseAddress, frame.count, 0) }) == frame.count else { return -1 }
    var head = [UInt8](repeating: 0, count: 4)
    guard recv(fd, &head, 4, MSG_WAITALL) == 4 else { return -1 }
    return Int(head[0]) | Int(head[1]) << 8 | Int(head[2]) << 16 | Int(head[3]) << 24
}

func linkPairTests() {
    let log = startLog()
    let m = MacSide(port: 48101), data = tempDir()

    // 메뉴를 누르지 않았으면 새 기기를 받지 않는다
    let p0 = Probe.peer(m, data, ["--pair", "yes"])
    check(waitFor(8) { p0.has("STATE waiting") } != nil, "bye 4 shown on windows: \(p0.out)")
    check(m.codes.isEmpty && !m.link.isConnected, "no code without menu")
    p0.end()
    check(logText(log).contains("새 기기 받는 중 아님"), "bye 4 logged")

    // 숫자를 거절하면 저장하지 않는다
    m.answer = false
    m.link.openPairing()
    let p1 = Probe.peer(m, data, ["--pair", "yes"])
    check(waitFor(8) { !m.codes.isEmpty && m.ended == 1 } != nil, "refused pairing ends")
    waitFor(1) { false }
    check(m.store.peer == nil && !m.link.isConnected && !p1.has("STATE connected"), "refused: nothing saved")
    check(m.codes.count == 1, "one attempt per menu click: \(m.codes)")
    p1.end()

    // 윈도우 쪽이 거절
    m.answer = true; m.codes = []
    m.link.openPairing()
    let pn = Probe.peer(m, data, ["--pair", "no"])
    check(waitFor(8) { m.ended == 2 } != nil, "windows refusal ends pairing")
    check(m.store.peer == nil && !m.link.isConnected, "windows refusal: nothing saved")
    pn.end()

    // 숫자를 보기 전에 끊고 다시 거는 것을 되풀이해 숫자를 맞춰 보지 못하게, 메뉴를 한 번 누르면 첫 인사도 한 번만 받는다
    m.codes = []
    m.link.openPairing()
    let first = abortedPairHello(port: m.port)
    check(first > 100, "first pairing hello is answered: \(first)")
    waitFor(1) { false }        // 맥이 앞 연결이 끊긴 것을 알 때까지
    let second = abortedPairHello(port: m.port)
    check(second >= 0 && second < 100, "second pairing hello after one menu click is refused: \(second)")
    check(m.codes.isEmpty, "aborted attempts show no code: \(m.codes)")

    // 양쪽이 맞다고 하면 붙는다
    m.codes = []
    let p2 = paired(m, data)
    check(m.codes.count == 1 && p2.code == m.codes.first, "same code both sides: \(m.codes) \(p2.code ?? "-")")
    check(m.store.peer != nil && FileManager.default.fileExists(atPath: data.appendingPathComponent("peer.json").path), "both saved")
    check(p2.has("test-mac"), "windows learns mac name")

    // 메시지가 양쪽으로 가고, 선 위에서는 읽히지 않는다
    m.link.send(.clipText("IEUM-PLAINTEXT-MARKER"))
    check(waitFor(3) { p2.has("MSG ClipText 21") } != nil, "mac to windows message")
    check(m.raw.count > 300 && m.raw.range(of: Data("IEUM-PLAINTEXT".utf8)) == nil, "wire is encrypted")
    m.link.send(.clipText(String(repeating: "가", count: 349_525)))   // 1,048,575바이트
    check(waitFor(5) { p2.has("MSG ClipText 349525") } != nil, "1MB text passes")
    p2.end()

    // 저장된 기기는 확인 없이 다시 붙는다
    check(waitFor(4) { !m.connected } != nil, "drop noticed")
    m.codes = []
    let p3 = Probe.peer(m, data, ["--say", "IEUM-PLAINTEXT-BACK"])
    check(waitFor(8) { m.connected && m.msgs.contains(.clipText("IEUM-PLAINTEXT-BACK")) } != nil, "reconnect and windows to mac message")
    check(m.codes.isEmpty, "no code on reconnect")
    p3.end()
    check(!logText(log).contains("IEUM-PLAINTEXT"), "log has no content")
    m.link.stop()
}

/// 맥 바꾸기: 새 맥과 확인이 끝날 때까지 지금 연결을 끊지 않는다.
func linkReplaceTests() {
    _ = startLog()
    let a = MacSide(port: 48121), b = MacSide(port: 48122), data = tempDir()
    let file = data.appendingPathComponent("peer.json")
    paired(a, data).end()
    check(waitFor(4) { !a.connected } != nil, "replace: setup")
    let old = try? Data(contentsOf: file)

    // 새 맥에서 아니라고 하면 아무것도 바뀌지 않는다
    b.answer = false
    b.link.openPairing()
    a.states = []
    let p = Probe.peer(a, data, ["--pair", "yes", "--replace-port", "48122"])
    check(waitFor(8) { a.connected } != nil, "replace: old mac connected")
    check(waitFor(8) { b.ended == 1 } != nil, "replace: refused by new mac")
    waitFor(1) { false }
    check(a.connected && !a.states.contains { if case .disconnected = $0 { return true }; return false }, "replace: refusal keeps old link \(a.states)")
    check((try? Data(contentsOf: file)) == old, "replace: refusal keeps saved mac")

    // 숫자가 떠 있는 동안에도 지금 연결은 그대로, 맞다고 하면 그때 갈아탄다
    b.answer = nil; b.codes = []
    var reply: ((Bool) -> Void)?
    b.link.onPairCode = { code, r in b.codes.append(code); reply = r }
    b.link.openPairing()
    check(waitFor(8) { !b.codes.isEmpty } != nil, "replace: new code")
    waitFor(1) { false }
    check(a.connected, "replace: old link alive while asking")
    reply?(true)
    check(waitFor(5) { b.store.peer != nil && !a.connected } != nil, "replace: moved to new mac")
    check(waitFor(3) { (try? Data(contentsOf: file)) != old } != nil, "replace: new mac saved")
    check(p.out.components(separatedBy: "NEWEND").count == 2, "replace: only the refusal ends the code page: \(p.out)")
    p.end(); a.link.stop(); b.link.stop()
}

func linkLostTests() {
    _ = startLog()
    let m = MacSide(port: 48102), data = tempDir()
    let p = paired(m, data)

    // 강제 종료 → 끊김 → 다시 켜면 자동 연결
    p.signal(SIGKILL)
    check(waitFor(3.5) { !m.connected } != nil, "kill noticed in 3.5s")
    let p2 = Probe.peer(m, data)
    check(waitFor(6) { m.connected } != nil, "reconnect in 6s")

    // 응답 없이 멈춤(잠자기·랜선 빠짐과 같은 상황)
    p2.signal(SIGSTOP)
    let t = waitFor(5) { !m.connected }
    check(t != nil && t! <= 3.6, "freeze noticed: \(t ?? -1)")
    check(m.lastReason?.contains("응답") == true, "freeze reason: \(m.states.last!)")
    p2.signal(SIGCONT)
    check(waitFor(8) { m.connected } != nil, "reconnect after freeze")

    // 맥이 내려갔다 올라와도 윈도우가 알아서 다시 건다
    m.link.stop()
    check(waitFor(5) { p2.has("STATE disconnected") } != nil, "windows notices mac stop")
    waitFor(1) { false }
    m.states = []
    m.link.start()
    check(waitFor(9) { m.connected } != nil, "reconnect after mac restart: \(m.states)")

    p2.end(); m.link.stop()
}

func linkTakeoverTests() {
    let log = startLog()
    let m = MacSide(port: 48106), data = tempDir()
    let p2 = paired(m, data)

    // 같은 기기가 새로 붙으면 옛 연결을 갈아 끼운다
    let p3 = Probe.peer(m, data)
    check(waitFor(6) { p3.has("STATE connected") } != nil, "newer connection accepted")
    check(m.connected, "still connected after takeover")
    p2.end(); p3.end()

    // 포트가 이미 쓰이는 중
    let m2 = MacSide(port: 48106)
    check(waitFor(3) { if case .failed(let r) = m2.states.last { return r.contains("48106") }; return false } != nil, "port in use reported: \(m2.states)")
    check(logText(log).contains("48106"), "port in use logged")
    m.link.stop()
    check(waitFor(8) { m2.states.last == .searching } != nil, "recovers when port is free: \(m2.states)")
    m2.link.stop()
}

func linkBadTests() {
    let log = startLog()
    let m = MacSide(port: 48103), data = tempDir()
    paired(m, data).end()
    waitFor(4) { !m.connected }

    for (kind, word) in [("oversize", "너무"), ("garbage", "종류"), ("replay", "암호")] {
        m.states = []
        let b = Probe.peer(m, data, ["--bad-frame", kind])
        check(waitFor(8) { m.states.contains { if case .connected = $0 { return true }; return false } && !m.connected } != nil, "\(kind): closed \(m.states)")
        b.end()
        check(logText(log).contains(word), "\(kind): reason logged")
        let ok = Probe.peer(m, data)
        check(waitFor(8) { m.connected } != nil, "\(kind): normal connect works after")
        ok.end(); waitFor(4) { !m.connected }
    }

    m.link.stop()
}

func linkStrangerTests() {
    let log = startLog()
    let m = MacSide(port: 48104), data = tempDir()
    paired(m, data).end()
    waitFor(4) { !m.connected }

    // 버전이 다른 상대
    let v = Probe.peer(m, data, ["--version", "2"])
    check(waitFor(8) { v.has("버전") } != nil && !m.connected, "version mismatch: \(v.out)")
    v.end()
    check(logText(log).contains("버전"), "version mismatch logged")

    // 모르는 기기: 저장된 맥 정보는 같지만 기기 열쇠가 다름
    let stranger = tempDir(), fm = FileManager.default
    try! fm.copyItem(at: data.appendingPathComponent("peer.json"), to: stranger.appendingPathComponent("peer.json"))
    let s = Probe.peer(m, stranger)
    check(waitFor(8) { s.has("모르는 기기") } != nil && !m.connected, "stranger rejected: \(s.out)")
    s.end()

    // 기기 번호는 훔쳤지만 열쇠는 없는 상대
    let good = try! Data(contentsOf: data.appendingPathComponent("identity.bin"))
    let theirs = try! Data(contentsOf: stranger.appendingPathComponent("identity.bin"))
    try! (good.prefix(16) + theirs.dropFirst(16)).write(to: stranger.appendingPathComponent("identity.bin"))
    let before = m.states.count
    let thief = Probe.peer(m, stranger)
    waitFor(3) { false }
    check(!m.connected && !m.states.dropFirst(before).contains { if case .connected = $0 { return true }; return false }, "stolen id rejected")
    check(logText(log).contains("서명"), "stolen id logged")
    thief.end()

    m.link.stop()
}

func linkSilentTests() {
    _ = startLog()
    let m = MacSide(port: 48107)
    waitFor(3) { m.states.last == .searching }

    // 아무 말이나 보내는 상대, 말없이 붙어만 있는 상대
    for junk in ["GET / HTTP/1.1\r\n\r\n", ""] {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        var a = sockaddr_in(); a.sin_family = sa_family_t(AF_INET); a.sin_port = m.port.bigEndian; a.sin_addr.s_addr = inet_addr("127.0.0.1")
        _ = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        _ = junk.withCString { write(fd, $0, strlen($0)) }
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)
        var c: UInt8 = 0
        check(waitFor(7) { read(fd, &c, 1) == 0 } != nil, "junk '\(junk.prefix(3))' closed")
        close(fd)
    }

    m.link.stop()
}

func linkFindTests() {
    _ = startLog()
    let m = MacSide(port: 48108), data = tempDir()
    paired(m, data).end()

    // 찾기: 저장된 기기에만 답하고, 새 기기 받는 중이면 모두에게 답한다
    func find(_ d: URL) -> String { let p = Probe(["discover", "--udp-port", "\(m.port)", "--data", d.path]); p.p.waitUntilExit(); waitFor(0.2) { false }; return p.out }
    let known = find(data)
    check(known.contains("FOUND ") && known.contains(":\(m.port)"), "known device gets answer: \(known)")
    let fresh = tempDir()
    check(find(fresh).contains("NONE"), "unknown device gets silence")
    m.link.openPairing()
    check(find(fresh).contains("FOUND"), "answer while pairing")
    m.link.stop()
}
