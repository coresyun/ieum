import CoreGraphics

/// 손으로 놓은 윈도우 자리: 왼쪽 위(맥 좌표)와 크기 배율.
struct Spot: Equatable { var x: Double, y: Double, zoom: Double }

/// 윈도우를 놓은 자리. spot이 없으면 edge 쪽 맨 바깥 모니터에 길이를 맞춰 붙인다. edge가 off면 화면 끝으로 넘기지 않는다.
struct Place: Equatable { var edge: Edge, spot: Spot? = nil }

/// 맥 모니터들 옆에 윈도우 상자를 놓는 계산. 좌표는 맥 전체 화면 좌표(왼쪽 위가 0,0), guest는 맥에서 본 윈도우 크기.
enum Layout {
    static let zooms = 0.2...4.0
    private static let sides: [Edge] = [.right, .left, .bottom, .top]

    /// 윈도우 상자.
    static func frame(_ p: Place, screens: [CGRect], guest: CGSize) -> CGRect {
        guard !screens.isEmpty else { return CGRect(origin: .zero, size: guest) }
        guard let s = p.spot else { return preset(p.edge == .off ? .right : p.edge, screens, guest) }
        let z = min(max(s.zoom, zooms.lowerBound), zooms.upperBound)
        return settle(CGRect(x: s.x, y: s.y, width: guest.width * z, height: guest.height * z), screens: screens)
    }

    /// 그쪽으로 가장 멀리 나온 모니터(같은 선에서 끝나면 함께)에 길이를 맞춰 붙인 상자.
    private static func preset(_ e: Edge, _ screens: [CGRect], _ guest: CGSize) -> CGRect {
        func out(_ r: CGRect) -> Double { switch e { case .left: -r.minX; case .top: -r.minY; case .bottom: r.maxY; default: r.maxX } }
        let far = screens.map(out).max()!, r = screens.filter { far - out($0) < 1 }.reduce(CGRect.null) { $0.union($1) }
        let side = e == .left || e == .right
        let z = min(max(side ? r.height / max(guest.height, 1) : r.width / max(guest.width, 1), zooms.lowerBound), zooms.upperBound)
        let w = guest.width * z, h = guest.height * z
        switch e {
        case .left: return CGRect(x: r.minX - w, y: r.minY, width: w, height: h)
        case .top: return CGRect(x: r.minX, y: r.minY - h, width: w, height: h)
        case .bottom: return CGRect(x: r.minX, y: r.maxY, width: w, height: h)
        default: return CGRect(x: r.maxX, y: r.minY, width: w, height: h)
        }
    }

    private static func overlaps(_ a: CGRect, _ b: CGRect) -> Bool { let i = a.intersection(b); return i.width > 0.01 && i.height > 0.01 }

    /// want에서 가장 가까운 놓을 자리: 어느 모니터와도 겹치지 않고, 한 모니터의 변에 짧은 쪽의 1/4 넘게 맞닿는다.
    /// snap이 있으면 그 거리 안에서 모니터의 끝선이나 가운데에 맞춘다.
    static func settle(_ want: CGRect, screens: [CGRect], snap: Double = 0) -> CGRect {
        let w = want.width, h = want.height
        var best: (CGRect, Double)?
        for r in screens { for e in sides {
            let side = e == .left || e == .right
            let len = side ? h : w, lo = side ? r.minY : r.minX, hi = side ? r.maxY : r.maxX, need = min(len, hi - lo) / 4
            let from = lo - len + need, to = hi - need, wish = side ? want.minY : want.minX
            var along = [min(max(wish, from), to)]
            if snap > 0, let s = [lo, hi - len, (lo + hi - len) / 2].filter({ abs($0 - wish) <= snap }).min(by: { abs($0 - wish) < abs($1 - wish) }) { along[0] = s }
            for o in screens where o != r { along += [side ? o.maxY : o.maxX, (side ? o.minY : o.minX) - len] }      // 다른 모니터를 막 벗어나는 자리
            for a in along where a >= from - 0.001 && a <= to + 0.001 {
                let g: CGRect
                switch e {
                case .right: g = CGRect(x: r.maxX, y: a, width: w, height: h)
                case .left: g = CGRect(x: r.minX - w, y: a, width: w, height: h)
                case .bottom: g = CGRect(x: a, y: r.maxY, width: w, height: h)
                default: g = CGRect(x: a, y: r.minY - h, width: w, height: h)
                }
                if screens.contains(where: { overlaps($0, g) }) { continue }
                let d = hypot(g.minX - want.minX, g.minY - want.minY)
                if d < (best?.1 ?? .infinity) { best = (g, d) }
            }
        } }
        return best?.0 ?? preset(.right, screens, want.size)
    }

    /// g에 맞닿은 맥 모니터와, 그 모니터에서 본 윈도우 쪽.
    static func touching(_ g: CGRect, _ screens: [CGRect]) -> [(screen: CGRect, side: Edge)] {
        screens.flatMap { r in sides.compactMap { e -> (screen: CGRect, side: Edge)? in
            let side = e == .left || e == .right, gap: Double
            switch e { case .right: gap = g.minX - r.maxX; case .left: gap = r.minX - g.maxX; case .bottom: gap = g.minY - r.maxY; default: gap = r.minY - g.maxY }
            let shared = side ? min(g.maxY, r.maxY) - max(g.minY, r.minY) : min(g.maxX, r.maxX) - max(g.minX, r.minX)
            return abs(gap) <= 1 && shared >= 1 ? (r, e) : nil
        } }
    }

    static func sides(_ g: CGRect, _ screens: [CGRect]) -> Set<Edge> { Set(touching(g, screens).map(\.side)) }

    /// p가 윈도우와 맞닿은 끝에 있고 바깥으로 움직이면, 넘어가는 쪽과 윈도우 변을 따라 0~1 자리. 아니면 nil.
    static func cross(at p: CGPoint, delta: CGVector, screens: [CGRect], guest g: CGRect) -> (side: Edge, f: Double)? {
        guard let r = screens.first(where: { $0.contains(p) }) else { return nil }
        for e in abs(delta.dx) >= abs(delta.dy) ? sides : sides.reversed() {
            let hit: Bool, beyond: CGPoint, gap: Double
            switch e {
            case .right: hit = delta.dx > 0 && p.x >= r.maxX - 1; beyond = CGPoint(x: r.maxX + 1, y: p.y); gap = g.minX - r.maxX
            case .left: hit = delta.dx < 0 && p.x < r.minX + 1; beyond = CGPoint(x: r.minX - 1, y: p.y); gap = r.minX - g.maxX
            case .top: hit = delta.dy < 0 && p.y < r.minY + 1; beyond = CGPoint(x: p.x, y: r.minY - 1); gap = r.minY - g.maxY
            default: hit = delta.dy > 0 && p.y >= r.maxY - 1; beyond = CGPoint(x: p.x, y: r.maxY + 1); gap = g.minY - r.maxY
            }
            guard hit, abs(gap) <= 1, !screens.contains(where: { $0.contains(beyond) }) else { continue }
            let side = e == .left || e == .right
            let at = side ? p.y : p.x, lo = side ? r.minY : r.minX, hi = side ? r.maxY : r.maxX, start = side ? g.minY : g.minX, len = side ? g.height : g.width
            guard at >= lo + EdgeGeometry.corner, at <= hi - EdgeGeometry.corner, at >= start, at <= start + len else { continue }
            return (e, (at - start) / len)
        }
        return nil
    }

    /// 높이 맞추기: 맥 모니터 r의 e쪽 변에서, 맥 자리 at이 윈도우 변의 f(0~1) 자리와 같은 높이라고 두 곳에서 짚었을 때의 윈도우 자리.
    /// 두 곳이 너무 가깝거나 뒤집혔거나 크기가 한계를 벗어나면 nil.
    static func fit(_ e: Edge, screen r: CGRect, marks: [(at: Double, f: Double)], guest: CGSize) -> Spot? {
        guard marks.count == 2, e != .off else { return nil }
        let a = marks[0], b = marks[1], side = e == .left || e == .right
        guard abs(b.f - a.f) >= 0.05, abs(b.at - a.at) >= 1 else { return nil }
        let len = (b.at - a.at) / (b.f - a.f), z = len / max(side ? guest.height : guest.width, 1)
        guard len > 0, zooms.contains(z) else { return nil }
        let start = a.at - a.f * len
        switch e {
        case .left: return Spot(x: r.minX - guest.width * z, y: start, zoom: z)
        case .top: return Spot(x: start, y: r.minY - guest.height * z, zoom: z)
        case .bottom: return Spot(x: start, y: r.maxY, zoom: z)
        default: return Spot(x: r.maxX, y: start, zoom: z)
        }
    }

    /// 윈도우와 맞닿지 않은 모니터에서 넘어가기: 윈도우가 다른 모니터의 그쪽에 붙어 있고, p가 있는 모니터의 그쪽 끝 너머에 다른 모니터가 없으면
    /// 떨어져 있어도 넘어간다(위아래로 쌓은 모니터 중 좁은 쪽). 들어가는 자리는 배치 그대로의 높이이고, 윈도우가 그 높이에 없으면 가장 가까운 끝이다
    /// (윈도우보다 위에 있는 모니터에서 넘어가면 윈도우 맨 위로 들어간다). 돌아올 때는 back대로, 윈도우와 맞닿은 모니터로 온다.
    static func crossFar(at p: CGPoint, delta: CGVector, screens: [CGRect], guest g: CGRect) -> (side: Edge, f: Double)? {
        guard let r = screens.first(where: { $0.contains(p) }) else { return nil }
        let on = sides(g, screens)
        for e in abs(delta.dx) >= abs(delta.dy) ? sides : sides.reversed() where on.contains(e) {
            let hit: Bool, gap: Double
            switch e {
            case .right: hit = delta.dx > 0 && p.x >= r.maxX - 1; gap = g.minX - r.maxX
            case .left: hit = delta.dx < 0 && p.x < r.minX + 1; gap = r.minX - g.maxX
            case .top: hit = delta.dy < 0 && p.y < r.minY + 1; gap = r.minY - g.maxY
            default: hit = delta.dy > 0 && p.y >= r.maxY - 1; gap = g.minY - r.maxY
            }
            guard hit, gap > 1 else { continue }
            let side = e == .left || e == .right
            let at = side ? p.y : p.x, lo = side ? r.minY : r.minX, hi = side ? r.maxY : r.maxX
            guard at >= lo + EdgeGeometry.corner, at <= hi - EdgeGeometry.corner else { continue }
            // 그 변에서 윈도우 쪽으로 가는 길에 다른 모니터가 있으면 그 모니터로 가는 것이다
            let way = side ? CGRect(x: e == .right ? r.maxX : g.maxX, y: at - 0.5, width: gap, height: 1) : CGRect(x: at - 0.5, y: e == .bottom ? r.maxY : g.maxY, width: 1, height: gap)
            guard !screens.contains(where: { $0.intersects(way) }) else { continue }
            let start = side ? g.minY : g.minX, len = side ? g.height : g.width, edge = min(EdgeGeometry.corner, len / 2)
            return (e, (min(max(at, start + edge), start + len - edge) - start) / len)
        }
        return nil
    }

    /// cross·crossFar의 반대: 윈도우의 그쪽 변 f 자리에서 돌아올 때의 맥 자리. 그 높이에 맞닿은 모니터가 있으면 그 모니터,
    /// 없으면 그 높이에서 윈도우 쪽으로 트인 다른 모니터(떨어져 있어도), 그것도 없으면 맞닿은 모니터 중 가장 가까운 끝.
    static func back(_ e: Edge, _ f: Double, screens: [CGRect], guest g: CGRect) -> CGPoint? {
        let side = e == .left || e == .right, at = side ? g.minY + f * g.height : g.minX + f * g.width
        func away(_ r: CGRect) -> Double { max((side ? r.minY : r.minX) - at, at - (side ? r.maxY : r.maxX), 0) }
        func gap(_ r: CGRect) -> Double { switch e { case .right: g.minX - r.maxX; case .left: r.minX - g.maxX; case .top: r.minY - g.maxY; default: g.minY - r.maxY } }
        let near = touching(g, screens).filter { $0.side == e }.map(\.screen)
        guard !near.isEmpty else { return nil }
        // 그 높이에서 윈도우까지 가는 길에 다른 모니터가 없는, 떨어진 모니터
        let far = screens.filter { r in
            guard away(r) == 0, gap(r) > 1 else { return false }
            let way = side ? CGRect(x: e == .right ? r.maxX : g.maxX, y: at - 0.5, width: gap(r), height: 1) : CGRect(x: at - 0.5, y: e == .bottom ? r.maxY : g.maxY, width: 1, height: gap(r))
            return !screens.contains { $0 != r && $0.intersects(way) }
        }.min { gap($0) < gap($1) }
        let r = near.first { away($0) == 0 } ?? far ?? near.min { away($0) < away($1) }!
        let lo = side ? r.minY : r.minX, long = side ? r.height : r.width
        return EdgeGeometry.point(on: r, edge: e, fraction: min(max((at - lo) / long, 1 / long), 1 - 1 / long))
    }

    /// 배율을 한계 안으로 맞추고, 맞닿은 모니터의 길이와 within(맥 좌표) 안으로 가까우면 딱 맞춘다.
    static func snapZoom(_ z: Double, frame g: CGRect, guest: CGSize, screens: [CGRect], within: Double) -> Double {
        let fits: [(Double, Double)] = touching(g, screens).map { $0.side == .left || $0.side == .right ? (Double($0.screen.height / guest.height), Double(guest.height)) : (Double($0.screen.width / guest.width), Double(guest.width)) }
        let near = fits.filter { abs($0.0 - z) * $0.1 <= within }.min { abs($0.0 - z) < abs($1.0 - z) }
        return min(max(near?.0 ?? z, zooms.lowerBound), zooms.upperBound)
    }

    /// 크기를 바꾼 상자. 모니터에 붙은 변은 그대로 두고 반대쪽으로 늘거나 준다.
    static func resized(_ g: CGRect, zoom z: Double, guest: CGSize, screens: [CGRect]) -> CGRect {
        let w = guest.width * z, h = guest.height * z, on = sides(g, screens)
        return settle(CGRect(x: on.contains(.left) ? g.maxX - w : g.minX, y: on.contains(.top) ? g.maxY - h : g.minY, width: w, height: h), screens: screens)
    }

    /// 가장 길게 맞닿은 쪽.
    static func side(_ g: CGRect, _ screens: [CGRect]) -> Edge? {
        func shared(_ t: (screen: CGRect, side: Edge)) -> Double { let i = t.screen.insetBy(dx: -2, dy: -2).intersection(g); return max(i.width, i.height) }
        return touching(g, screens).max(by: { shared($0) < shared($1) })?.side
    }

    /// 자리를 통째로 받지 못하는 옛 윈도우 앱에 알려 줄 값: 놓인 쪽(1 왼쪽 2 오른쪽 3 위 4 아래)과 가운데에서 민 거리.
    static func legacy(_ g: CGRect, screens: [CGRect]) -> (edge: UInt8, shift: Int32) {
        guard let e = side(g, screens) else { return (2, 0) }
        let all = screens.reduce(CGRect.null) { $0.union($1) }, side = e == .left || e == .right
        return ([.left: 1, .right: 2, .top: 3, .bottom: 4][e] ?? 2, Int32(((side ? g.midY - all.midY : g.midX - all.midX)).rounded()))
    }
}
