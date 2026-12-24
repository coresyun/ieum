import Foundation

/// 모니터 한 대. 위치와 크기는 그 컴퓨터가 쓰는 좌표.
struct Monitor: Equatable { var x: Int32, y: Int32, w: Int32, h: Int32, name: String }

/// 한 컴퓨터의 모니터 현황. 맥·윈도우 어느 쪽이든 같은 모양으로 보낸다.
struct Displays: Equatable {
    static let none: UInt8 = 0xFF, maxCount = 16, maxName = 60
    /// 상대 컴퓨터가 놓인 쪽: 0 모름 1 왼쪽 2 오른쪽 3 위 4 아래
    var edge: UInt8 = 0
    /// 지금 마우스가 있는 모니터 번호. 상대 컴퓨터에 있으면 none.
    var active: UInt8 = Displays.none
    /// 화면 배율(%). 서로 다른 컴퓨터의 크기를 견줄 때 쓴다.
    var scale: UInt16 = 100
    var list: [Monitor]
}

/// 두 컴퓨터의 모니터를 한 그림에 놓는 계산. 그리기는 하지 않는다. C#의 Board와 같은 값이 나와야 한다.
struct Board: Equatable {
    struct Box: Equatable { var x: Double, y: Double, w: Double, h: Double, name: String, size: String, on: Bool, linked: Bool }
    var boxes: [Box], w: Double, h: Double

    /// host는 마우스·키보드가 붙은 쪽, guest는 넘어가는 쪽. 끊겼으면 away 쪽을 점선으로 그린다. 정보가 없으면 이름만 있는 한 대로 그린다.
    /// shift는 guest를 가운데에서 옆으로 민 거리(host 좌표). frame이 있으면 그 대신 guest 전체를 그 자리와 크기(host 좌표)로 놓는다.
    static func make(host: Displays?, guest: Displays?, hostName: String, guestName: String, linked: Bool, hostAway: Bool, shift: Double = 0,
                     frame: (x: Double, y: Double, w: Double, h: Double)? = nil) -> Board {
        func place(_ d: Displays?, _ name: String) -> (r: [(x: Double, y: Double, w: Double, h: Double)], w: Double, h: Double, x0: Double, y0: Double, k: Double) {
            let k = 100 / Double(max(d?.scale ?? 100, 1))
            let l = d?.list ?? [Monitor(x: 0, y: 0, w: 1920, h: 1080, name: name)]
            let x0 = l.map { Double($0.x) }.min()!, y0 = l.map { Double($0.y) }.min()!
            let r = l.map { (x: (Double($0.x) - x0) * k, y: (Double($0.y) - y0) * k, w: Double($0.w) * k, h: Double($0.h) * k) }
            return (r, r.map { $0.x + $0.w }.max()!, r.map { $0.y + $0.h }.max()!, x0, y0, k)
        }
        let a = place(host, hostName), gap: Double
        var b = place(guest, guestName), ax = 0.0, ay = 0.0, bx = 0.0, by = 0.0
        gap = max(a.w, b.w) * 0.07
        if let f = frame, host != nil {
            let fx = (f.x - a.x0) * a.k, fy = (f.y - a.y0) * a.k, sx = f.w * a.k / b.w, sy = f.h * a.k / b.h
            b.r = b.r.map { (x: $0.x * sx, y: $0.y * sy, w: $0.w * sx, h: $0.h * sy) }; b.w = f.w * a.k; b.h = f.h * a.k
            ax = max(0, -fx); ay = max(0, -fy); bx = fx + ax; by = fy + ay
        } else { switch host?.edge ?? 0 {
        case 1: ax = b.w + gap; (ay, by) = along(a.h, b.h, shift)
        case 3: ay = b.h + gap; (ax, bx) = along(a.w, b.w, shift)
        case 4: by = a.h + gap; (ax, bx) = along(a.w, b.w, shift)
        default: bx = a.w + gap; (ay, by) = along(a.h, b.h, shift)
        } }
        let onHost = !linked ? !hostAway : host.map { $0.active != Displays.none } ?? false
        var boxes: [Box] = []
        func add(_ d: Displays?, _ p: [(x: Double, y: Double, w: Double, h: Double)], _ name: String, _ ox: Double, _ oy: Double, on: Bool, linked: Bool) {
            // 마우스가 있는 모니터를 모르면 첫 번째로 본다
            let active = d.map { Int($0.active) < $0.list.count ? Int($0.active) : 0 } ?? 0
            for (i, r) in p.enumerated() {
                let m = d?.list[i]
                boxes.append(Box(x: ox + r.x, y: oy + r.y, w: r.w, h: r.h, name: m.map { $0.name.isEmpty ? name : $0.name } ?? name,
                                 size: !linked ? "연결 안 됨" : m.map { "\($0.w)×\($0.h)" } ?? "", on: on && linked && i == active, linked: linked))
            }
        }
        add(host, a.r, hostName, ax, ay, on: onHost, linked: linked || !hostAway)
        add(guest, b.r, guestName, bx, by, on: !onHost, linked: linked || hostAway)
        return Board(boxes: boxes, w: max(ax + a.w, bx + b.w), h: max(ay + a.h, by + b.h))
    }

    /// 맞닿은 변을 따라 두 상자의 시작 자리.
    private static func along(_ a: Double, _ b: Double, _ shift: Double) -> (Double, Double) {
        let from = -a / 2, to = limit(shift, a, b) - b / 2, first = min(from, to)
        return (from - first, to - first)
    }

    /// 두 상자가 맞닿은 부분이 짧은 쪽의 1/4은 남게 한다.
    static func limit(_ shift: Double, _ a: Double, _ b: Double) -> Double {
        let most = (a + b) / 2 - min(a, b) / 4
        return min(max(shift, -most), most)
    }
}
