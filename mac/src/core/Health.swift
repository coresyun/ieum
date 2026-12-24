import Foundation

/// 윈도우에 넘어가 있는 동안 어디서 늦어지는지 가리는 숫자. 횟수와 시간만 세고, 마우스 위치나 누른 키는 담지 않는다.
/// 입력을 가로채는 스레드와 연결 스레드가 함께 쓴다.
final class Health {
    struct Stats: Equatable {
        /// 보낸 마우스 이동 수.
        var moves = 0
        /// 입력 하나를 처리하는 데 가장 오래 걸린 시간(ms). 길면 맥 쪽에서 늦는 것이다.
        var slowest = 0.0
        /// 맥이 느리다고 가로채기를 잠깐 끈 횟수.
        var timeouts = 0
        /// 움직이는 도중에 이동과 이동 사이가 50·100·250ms 넘게 벌어진 횟수.
        var gaps = [0, 0, 0]
        /// 윈도우가 답한 횟수, 가장 늦은 답(ms), 50ms 넘게 걸린 횟수. 늦으면 네트워크나 윈도우 쪽이다.
        var pings = 0, rttMax = 0.0, rttSlow = 0
        /// 보내는 것이 밀려서 건너뛴 이동 수.
        var skipped = 0
    }

    private let lock = NSLock()
    private var s = Stats(), last: Double?

    func event(took ms: Double, move: Bool, at t: Double) {
        lock.lock(); defer { lock.unlock() }
        s.slowest = max(s.slowest, ms)
        guard move else { return }
        s.moves += 1
        if let l = last, t - l < 1 {
            let gap = (t - l) * 1000
            if gap >= 250 { s.gaps[2] += 1 } else if gap >= 100 { s.gaps[1] += 1 } else if gap >= 50 { s.gaps[0] += 1 }
        }
        last = t
    }
    func timeout() { lock.lock(); s.timeouts += 1; lock.unlock() }
    func ping(rtt ms: Double) { lock.lock(); s.pings += 1; s.rttMax = max(s.rttMax, ms); if ms >= 50 { s.rttSlow += 1 }; lock.unlock() }
    func skipped() { lock.lock(); s.skipped += 1; lock.unlock() }

    /// 지금까지 센 것을 돌려주고 처음부터 다시 센다.
    func take() -> Stats {
        lock.lock(); defer { lock.unlock() }
        let r = s; s = Stats(); last = nil
        return r
    }

    static func line(_ s: Stats, seconds: Double) -> String {
        func ms(_ v: Double) -> String { v >= 10 ? String(format: "%.0f", v) : String(format: "%.1f", v) }
        return String(format: "%.1f초", seconds) + " · 이동 \(s.moves) · 처리 최대 \(ms(s.slowest))ms · 탭 꺼짐 \(s.timeouts)"
            + " · 끊김 50ms \(s.gaps[0]), 100ms \(s.gaps[1]), 250ms \(s.gaps[2])"
            + " · 응답 \(s.pings)회 최대 \(ms(s.rttMax))ms, 50ms 넘음 \(s.rttSlow) · 건너뜀 \(s.skipped)"
    }
}
