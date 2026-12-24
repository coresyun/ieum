import CryptoKit
import Foundation
import Network

enum LinkState: Equatable {
    case searching
    case connected(peerName: String)
    case disconnected(reason: String)
    case failed(reason: String)
}

enum ByeReason: UInt8 {
    case version = 1, unknownDevice, quit, notPairing, refused
    var text: String {
        switch self {
        case .version: return "앱 버전이 다름"
        case .unknownDevice: return "모르는 기기"
        case .quit: return "상대가 종료함"
        case .notPairing: return "새 기기 받는 중 아님"
        case .refused: return "새 기기 확인을 취소함"
        }
    }
}

/// 멈추지 않는 시계(잠자는 동안도 흐른다).
private func now() -> Double { Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9 }

/// 윈도우가 걸어 오는 연결을 받고, 확인하고, 지켜본다. 내부 일은 모두 `q`에서, 콜백은 메인에서.
final class Link {
    var onState: ((LinkState) -> Void)?
    var onMsg: ((Msg) -> Void)?
    /// 파일을 끌고 주고받는 소식. 양이 많아 메인을 거치지 않고 `q`에서 바로 부른다.
    var onFile: ((Msg) -> Void)?
    var onPairCode: ((String, @escaping (Bool) -> Void) -> Void)?
    /// 숫자 확인이 끝남(성공·거절·끊김 모두). 떠 있는 확인 창을 닫을 때 쓴다.
    var onPairEnded: (() -> Void)?
    /// 넘어가 있는 동안의 점검 숫자를 여기에 센다.
    var health: Health?
    /// 넘어가 있는 동안에는 윈도우가 답하는 시간을 더 자주 잰다.
    func setBusy(_ on: Bool) { q.async { self.busy = on } }
    private var busy = false
    /// 시험용: 선 위로 오간 바이트 그대로.
    var onRawBytes: ((Data) -> Void)?

    private let identity: Identity, peers: PeerStore, name: String
    private let tcpPort: UInt16, udpPort: UInt16
    private let q = DispatchQueue(label: "ieum.link", qos: .userInteractive)
    private var running = false
    private var listener: NWListener?
    private var udp: DispatchSourceRead?
    private var conns: [Conn] = []
    private var active: Conn?
    private var pairingUntil = 0.0
    private var timer: DispatchSourceTimer?
    private var activity: NSObjectProtocol?

    init(identity: Identity, peers: PeerStore, name: String, tcpPort: UInt16 = 47821, udpPort: UInt16 = 47822) {
        self.identity = identity; self.peers = peers
        self.name = Self.fit(name)
        self.tcpPort = tcpPort; self.udpPort = udpPort
    }

    private static func fit(_ s: String) -> String {
        var s = s
        while s.utf8.count > Wire.maxName { s.removeLast() }
        return s
    }

    /// 확인을 마친 윈도우가 아직 없음(처음 연결 전).
    var needsPairing: Bool { q.sync { peers.peer == nil } }

    var isConnected: Bool { q.sync { active != nil } }

    func start() { q.async { self.running = true; self.listen() } }

    func stop() {
        q.sync {
            running = false; pairingUntil = 0
            for c in conns { close(c, "맥 앱이 꺼짐", bye: .quit, quiet: true) }
            listener?.cancel(); listener = nil
            udp?.cancel(); udp = nil
        }
    }

    func send(_ m: Msg) {
        if case .clipText(let t) = m, t.utf8.count > Wire.maxClip { return }
        q.async {
            guard let c = self.active else { return }
            if case .mouseMove = m {
                if c.inFlight >= 16 { c.pendingMove = m; self.health?.skipped(); return }     // 네트워크가 밀리면 최신 위치만
                c.pendingMove = nil
            }
            self.flushMove(c)
            self.sendSealed(c, m)
        }
    }

    /// 지금부터 `seconds`초 동안 새 기기를 한 번 받는다.
    func openPairing(seconds: TimeInterval = 60) {
        q.async { self.pairingUntil = now() + seconds; Log.write("새 기기", "받기 시작") }
    }

    private func emit(_ s: LinkState) { DispatchQueue.main.async { self.onState?(s) } }

    // MARK: 기다리기

    private func listen() {
        guard running, listener == nil else { return }
        let tcp = NWProtocolTCP.Options(); tcp.noDelay = true
        guard let l = try? NWListener(using: NWParameters(tls: nil, tcp: tcp), on: NWEndpoint.Port(rawValue: tcpPort)!) else {
            return listenFailed("포트 \(tcpPort)을 열 수 없음")
        }
        listener = l
        l.newConnectionHandler = { [weak self] in self?.accept($0) }
        l.stateUpdateHandler = { [weak self, weak l] s in
            guard let self, let l, self.listener === l else { return }
            switch s {
            case .ready:
                Log.write("대기", "TCP \(self.tcpPort)")
                self.startUDP()
                self.emit(.searching)
            case .failed(let e), .waiting(let e):
                let inUse = e == .posix(.EADDRINUSE)
                l.cancel(); self.listener = nil
                self.listenFailed(inUse ? "포트 \(self.tcpPort)을 다른 프로그램이 쓰고 있음" : "포트 \(self.tcpPort)을 열 수 없음(\(e))")
            default: break
            }
        }
        l.start(queue: q)
    }

    private func listenFailed(_ reason: String) {
        Log.write("시작 실패", reason)
        emit(.failed(reason: reason))
        q.asyncAfter(deadline: .now() + 5) { self.listen() }
    }

    /// 윈도우가 보내는 "맥 어디 있어요" 신호에 답한다.
    private func startUDP() {
        guard udp == nil else { return }
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        var a = sockaddr_in()
        a.sin_family = sa_family_t(AF_INET); a.sin_port = udpPort.bigEndian; a.sin_addr.s_addr = INADDR_ANY
        let len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let ok = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(fd, $0, len) } } == 0
        guard fd >= 0, ok else {
            Log.write("찾기 대기 실패", "UDP \(udpPort) \(String(cString: strerror(errno)))")
            if fd >= 0 { Darwin.close(fd) }
            return
        }
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)
        let src = DispatchSource.makeReadSource(fileDescriptor: fd, queue: q)
        src.setEventHandler { [weak self] in
            var buf = [UInt8](repeating: 0, count: 64)
            var from = sockaddr_in(), flen = len
            while true {
                let n = withUnsafeMutablePointer(to: &from) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { recvfrom(fd, &buf, buf.count, 0, $0, &flen) } }
                guard n >= 0 else { return }
                guard let self, let reply = self.answer(Data(buf[0..<n])) else { continue }
                _ = reply.withUnsafeBytes { r in withUnsafePointer(to: &from) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { sendto(fd, r.baseAddress, r.count, 0, $0, flen) } } }
            }
        }
        src.setCancelHandler { Darwin.close(fd) }
        src.resume()
        udp = src
    }

    private func answer(_ d: Data) -> Data? {
        guard d.count == 22, d.prefix(5) == Data("IEUMQ".utf8) else { return nil }
        guard peers.peer?.deviceId == Data(d.suffix(16)) || now() < pairingUntil else { return nil }
        return Data("IEUMR".utf8) + Data([Wire.version]) + identity.deviceId + le(tcpPort)
    }

    // MARK: 연결 하나

    private enum Phase { case hello, reveal, auth, confirm, ready }

    private final class Conn {
        let nw: NWConnection
        var phase = Phase.hello, closed = false, pairing = false
        let started = now()
        var lastRecv = now(), lastPing = 0.0, phaseSince = now()
        var pingAt = 0.0                    // 답을 기다리는 물음을 보낸 때
        var transcript = Data(), cipher: FrameCipher?
        let eph = P256.KeyAgreement.PrivateKey(), nonceM = randomBytes(32)
        var deviceId = Data(), staticW = Data(), commit = Data(), ephW = Data(), nonceW = Data()
        var localOk = false, peerName: String?
        var inFlight = 0, pendingMove: Msg?
        init(_ nw: NWConnection) { self.nw = nw }
        /// 확인이 끝나기 전에는 작은 프레임만 받는다.
        var limit: Int { phase == .ready ? Wire.maxFrame : 512 }
    }

    private func accept(_ nw: NWConnection) {
        guard running, conns.count < 8 else { nw.cancel(); return }
        let c = Conn(nw)
        conns.append(c)
        nw.stateUpdateHandler = { [weak self, weak c] s in
            guard let self, let c else { return }
            if case .failed(let e) = s { self.close(c, "네트워크 끊김(\(e))") }
        }
        nw.start(queue: q)
        startTimer()
        readFrame(c)
    }

    private func readFrame(_ c: Conn) {
        c.nw.receive(minimumIncompleteLength: 4, maximumLength: 4) { [weak self, weak c] d, _, _, _ in
            guard let self, let c, !c.closed else { return }
            guard let d, d.count == 4 else { return self.close(c, "상대가 연결을 닫음") }
            let n = Int(d.le(0) as UInt32)
            guard n > 0, n <= c.limit else { return self.close(c, "프레임 길이가 너무 큼(\(n))") }
            self.readBody(c, header: d, count: n)
        }
    }

    private func readBody(_ c: Conn, header: Data, count: Int) {
        c.nw.receive(minimumIncompleteLength: count, maximumLength: count) { [weak self, weak c] b, _, _, _ in
            guard let self, let c, !c.closed else { return }
            guard let b, b.count == count else { return self.close(c, "상대가 연결을 닫음") }
            self.raw(header + b)
            c.lastRecv = now()
            self.handle(c, b)
            if !c.closed { self.readFrame(c) }
        }
    }

    private func raw(_ d: Data) { if let cb = onRawBytes { DispatchQueue.main.async { cb(d) } } }

    private func write(_ c: Conn, _ d: Data) {
        raw(d)
        c.inFlight += 1
        c.nw.send(content: d, completion: .contentProcessed { [weak self, weak c] _ in
            guard let self, let c else { return }
            c.inFlight -= 1
            if c.inFlight < 16, !c.closed { self.flushMove(c) }
        })
    }

    private func flushMove(_ c: Conn) {
        if let m = c.pendingMove { c.pendingMove = nil; sendSealed(c, m) }
    }

    private func sendPlain(_ c: Conn, _ body: Data) { write(c, le(UInt32(body.count)) + body) }
    private func sendSealed(_ c: Conn, _ m: Msg) { if let f = c.cipher?.seal(m.encode()) { write(c, f) } }
    private func setPhase(_ c: Conn, _ p: Phase) { c.phase = p; c.phaseSince = now() }

    private func handle(_ c: Conn, _ body: Data) {
        switch c.phase {
        case .hello: hello(c, Data(body))
        case .reveal: reveal(c, Data(body))
        case .auth, .confirm, .ready:
            let plain: Data
            do { plain = try c.cipher!.open(body: body) } catch { return close(c, "암호가 맞지 않는 프레임") }
            let m: Msg
            do { m = try Msg.decode(plain) } catch WireError.unknownType(let t) { return close(c, "모르는 종류의 메시지(\(t))") }
            catch { return close(c, "망가진 메시지") }
            message(c, m)
        }
    }

    private func hello(_ c: Conn, _ b: Data) {
        guard b.count >= 6, b.prefix(4) == Data("IEUM".utf8) else { return close(c, "이음이 아닌 상대") }
        guard b[4] == Wire.version else { return close(c, "앱 버전이 다름(맥 \(Wire.version), 윈도우 \(b[4]))", bye: .version) }
        c.pairing = b[5] == 1
        guard b.count == (c.pairing ? 54 : 119) else { return close(c, "망가진 첫 인사") }
        c.deviceId = Data(b[6..<22])
        if c.pairing {
            guard now() < pairingUntil, !conns.contains(where: { $0 !== c && $0.pairing && !$0.closed }) else {
                return close(c, ByeReason.notPairing.text, bye: .notPairing)
            }
            // 메뉴를 한 번 누르면 첫 인사도 한 번만 받는다. 숫자가 뜬 뒤에 닫으면, 숫자를 보기 전에 끊고
            // 다시 거는 것을 60초 동안 되풀이해 양쪽 숫자가 우연히 같아질 때까지 맞춰 볼 수 있다
            pairingUntil = 0
            c.commit = Data(b[22..<54])
        } else {
            guard let p = peers.peer, p.deviceId == c.deviceId else { return close(c, ByeReason.unknownDevice.text, bye: .unknownDevice) }
            c.staticW = p.publicKey
            c.ephW = Data(b[22..<87]); c.nonceW = Data(b[87..<119])
        }
        var r = identity.deviceId + c.eph.publicKey.x963Representation + c.nonceM
        if c.pairing { r += identity.publicKey }
        c.transcript = b + r
        sendPlain(c, r)
        if c.pairing { setPhase(c, .reveal) } else { startCipher(c) }
    }

    private func reveal(_ c: Conn, _ b: Data) {
        guard b.count == 162 else { return close(c, "망가진 두 번째 인사") }
        c.staticW = Data(b[0..<65]); c.ephW = Data(b[65..<130]); c.nonceW = Data(b[130..<162])
        guard Handshake.commit(staticW: c.staticW, ephW: c.ephW, nonceW: c.nonceW) == c.commit else {
            return close(c, "처음 보낸 약속값과 다름")
        }
        c.transcript += b
        startCipher(c)
    }

    private func startCipher(_ c: Conn) {
        guard let pub = try? P256.KeyAgreement.PublicKey(x963Representation: c.ephW),
              let shared = try? c.eph.sharedSecretFromKeyAgreement(with: pub) else { return close(c, "잘못된 임시 열쇠") }
        let k = Handshake.deriveKeys(shared: shared, nonceW: c.nonceW, nonceM: c.nonceM)
        c.cipher = FrameCipher(sendKey: k.m2w, recvKey: k.w2m)
        let digest = Handshake.authDigest(role: Handshake.roleMac, transcript: c.transcript)
        setPhase(c, .auth)
        sendSealed(c, .auth(Handshake.sign(digest, with: identity.signingKey)))
    }

    private func message(_ c: Conn, _ m: Msg) {
        if case .bye(let r) = m { return close(c, ByeReason(rawValue: r)?.text ?? "상대가 끊음(\(r))") }
        switch (c.phase, m) {
        case (.auth, .auth(let sig)):
            let digest = Handshake.authDigest(role: Handshake.roleWindows, transcript: c.transcript)
            guard Handshake.verify(sig, digest: digest, publicKey: c.staticW) else { return close(c, "서명이 맞지 않음") }
            if c.pairing { askCode(c) } else { ready(c, name: peers.peer?.name ?? "") }
        case (.auth, _): close(c, "순서가 틀린 메시지")
        case (_, .ping(let s)): sendSealed(c, .pong(s))
        case (_, .pong): if c.pingAt > 0 { health?.ping(rtt: (now() - c.pingAt) * 1000); c.pingAt = 0 }
        case (.confirm, .pairOk(let name)): c.peerName = name; finishPairing(c)
        case (.ready, .auth), (.ready, .pairOk), (.confirm, _): close(c, "순서가 틀린 메시지")
        case (_, let m) where m.isFile: onFile?(m)
        default: DispatchQueue.main.async { self.onMsg?(m) }
        }
    }

    private func askCode(_ c: Conn) {
        setPhase(c, .confirm)
        let code = Handshake.sas(staticW: c.staticW, ephW: c.ephW, nonceW: c.nonceW,
                                 staticM: identity.publicKey, ephM: c.eph.publicKey.x963Representation, nonceM: c.nonceM)
        DispatchQueue.main.async {
            self.onPairCode?(code) { [weak self, weak c] yes in
                self?.q.async {
                    guard let self, let c, !c.closed, c.phase == .confirm, !c.localOk else { return }
                    guard yes else { return self.close(c, ByeReason.refused.text, bye: .refused) }
                    c.localOk = true
                    self.sendSealed(c, .pairOk(name: self.name))
                    self.finishPairing(c)
                }
            }
        }
    }

    private func finishPairing(_ c: Conn) {
        guard c.localOk, let name = c.peerName else { return }
        do { try peers.save(Peer(deviceId: c.deviceId, publicKey: c.staticW, name: name)) }
        catch { return close(c, "기기 정보를 저장하지 못함") }
        Log.write("새 기기", "저장함")
        DispatchQueue.main.async { self.onPairEnded?() }
        ready(c, name: name)
    }

    private func ready(_ c: Conn, name: String) {
        setPhase(c, .ready)
        let old = active
        active = c
        if let old { close(old, "새 연결로 바뀜") }
        if activity == nil {                // 뒤에 있어도 맥이 앱을 재우지 않게(잠자기는 막지 않음)
            activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "연결 유지")
        }
        Log.write("연결됨", "\(c.nw.endpoint)")
        emit(.connected(peerName: name))
    }

    private func close(_ c: Conn, _ reason: String, bye: ByeReason? = nil, quiet: Bool = false) {
        guard !c.closed else { return }
        c.closed = true
        conns.removeAll { $0 === c }
        if let bye {
            if c.cipher != nil { sendSealed(c, .bye(bye.rawValue)) } else { sendPlain(c, Msg.bye(bye.rawValue).encode()) }
            c.nw.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { [nw = c.nw] _ in nw.cancel() })
        } else { c.nw.cancel() }
        if conns.isEmpty { timer?.cancel(); timer = nil }
        Log.write(c.phase == .ready ? "끊김" : "연결 거절", reason)
        if c.phase == .confirm { DispatchQueue.main.async { self.onPairEnded?() } }
        let wasActive = active === c
        if wasActive {
            active = nil
            if let a = activity { ProcessInfo.processInfo.endActivity(a); activity = nil }
        }
        if !quiet, wasActive || (c.phase == .confirm && active == nil) { emit(.disconnected(reason: reason)) }
    }

    // MARK: 지켜보기

    private func startTimer() {
        guard timer == nil else { return }
        let t = DispatchSource.makeTimerSource(queue: q)
        t.schedule(deadline: .now() + 0.25, repeating: 0.25, leeway: .milliseconds(50))
        t.setEventHandler { [weak self] in self?.tick() }
        t.resume()
        timer = t
    }

    private func tick() {
        let t = now()
        for c in conns {
            switch c.phase {
            case .hello, .reveal, .auth:
                if t - c.started > 5 { close(c, "인사가 5초 안에 끝나지 않음") }
            case .confirm, .ready:
                if t - c.lastRecv > 3 { close(c, "3초 동안 응답 없음") }
                else if c.phase == .confirm, t - c.phaseSince > 60 { close(c, "숫자 확인 시간이 지남", bye: .refused) }
                else if t - c.lastPing >= (busy ? 0.2 : 1) { c.lastPing = t; if c.pingAt == 0 { c.pingAt = t }; sendSealed(c, .ping(0)) }
            }
        }
    }
}
