import Foundation

func healthTests() {
    let h = Health()
    // 이동 사이가 벌어진 횟수: 50ms·100ms·250ms 넘음. 1초 넘게 쉰 것은 손을 멈춘 것으로 보고 세지 않는다
    var t = 10.0
    for gap in [0.008, 0.008, 0.06, 0.008, 0.12, 0.3, 0.008, 2.0, 0.008] { t += gap; h.event(took: 0.2, move: true, at: t) }
    h.event(took: 3.5, move: false, at: t + 0.4)        // 키·버튼은 벌어진 횟수에 넣지 않는다
    h.timeout()
    h.ping(rtt: 4); h.ping(rtt: 80); h.ping(rtt: 12)
    h.skipped()
    let s = h.take()
    check(s.moves == 9, "health counts moves: \(s.moves)")
    check(s.gaps == [1, 1, 1], "health gaps by size: \(s.gaps)")
    check(s.slowest == 3.5, "health slowest handling: \(s.slowest)")
    check(s.timeouts == 1 && s.skipped == 1, "health timeouts and skipped")
    check(s.pings == 3 && s.rttMax == 80 && s.rttSlow == 1, "health replies: \(s.pings) \(s.rttMax) \(s.rttSlow)")
    check(h.take() == Health.Stats(), "health starts over after take")
    // 처음 이동은 앞선 것이 없으니 벌어진 것으로 세지 않는다
    h.event(took: 0.1, move: true, at: 500)
    check(h.take().gaps == [0, 0, 0], "health first move is no gap")
    let line = Health.line(s, seconds: 18.14)
    check(line == "18.1초 · 이동 9 · 처리 최대 3.5ms · 탭 꺼짐 1 · 끊김 50ms 1, 100ms 1, 250ms 1 · 응답 3회 최대 80ms, 50ms 넘음 1 · 건너뜀 1", "health line: \(line)")
}
