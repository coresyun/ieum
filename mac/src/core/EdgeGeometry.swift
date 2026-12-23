import CoreGraphics

enum Edge: String, CaseIterable { case off, left, right, top, bottom }

/// 윈도우를 놓은 자리: 어느 쪽인지와, 가운데에서 옆으로 민 거리(맥 좌표).
struct Place: Equatable { var edge: Edge, shift = 0.0 }

/// 화면 끝 계산. 좌표는 맥 전체 화면 좌표(왼쪽 위가 0,0).
enum EdgeGeometry {
    static let corner = 8.0

    /// p가 그 방향 바깥 끝에 있고 바깥으로 움직이면 끝을 따라 0~1 비율, 아니면 nil.
    static func crossing(at p: CGPoint, delta: CGVector, screens: [CGRect], edge: Edge) -> Double? {
        guard let r = screens.first(where: { $0.contains(p) }) else { return nil }
        let hit: Bool, beyond: CGPoint
        switch edge {
        case .off: return nil
        case .right: hit = delta.dx > 0 && p.x >= r.maxX - 1; beyond = CGPoint(x: r.maxX + 1, y: p.y)
        case .left: hit = delta.dx < 0 && p.x < r.minX + 1; beyond = CGPoint(x: r.minX - 1, y: p.y)
        case .top: hit = delta.dy < 0 && p.y < r.minY + 1; beyond = CGPoint(x: p.x, y: r.minY - 1)
        case .bottom: hit = delta.dy > 0 && p.y >= r.maxY - 1; beyond = CGPoint(x: p.x, y: r.maxY + 1)
        }
        guard hit, !screens.contains(where: { $0.contains(beyond) }) else { return nil }
        let side = edge == .left || edge == .right
        let along = side ? p.y - r.minY : p.x - r.minX, length = side ? r.height : r.width
        guard along >= corner, along <= length - corner else { return nil }
        return along / length
    }

    /// 윈도우를 옆으로 밀어 놓았을 때: 맥 끝의 자리와 같은 높이가 윈도우 어디인지 0~1. 마주 보는 곳이 없으면 가까운 끝.
    static func level(_ p: CGPoint, screens: [CGRect], edge: Edge, shift: Double, guest: CGSize) -> Double {
        let (start, length) = facing(screens, edge, shift, guest)
        return min(max(((edge == .left || edge == .right ? p.y : p.x) - start) / length, 0), 1)
    }

    /// level의 반대: 윈도우에서 돌아올 때 같은 높이의 맥 자리. 그 높이에 모니터가 없으면 가장 가까운 모니터 끝.
    static func back(_ f: Double, screens: [CGRect], edge: Edge, shift: Double, guest: CGSize) -> CGPoint? {
        guard edge != .off else { return nil }
        let (start, length) = facing(screens, edge, shift, guest), at = start + f * length, side = edge == .left || edge == .right
        func away(_ r: CGRect) -> Double { let lo = side ? r.minY : r.minX, hi = side ? r.maxY : r.maxX; return max(lo - at, at - hi, 0) }
        func out(_ r: CGRect) -> Double { switch edge { case .right: r.maxX; case .left: -r.minX; case .top: -r.minY; default: r.maxY } }
        guard let r = screens.min(by: { (away($0), -out($0)) < (away($1), -out($1)) }) else { return nil }
        let lo = side ? r.minY : r.minX, long = side ? r.height : r.width
        return point(on: r, edge: edge, fraction: min(max((at - lo) / long, 1 / long), 1 - 1 / long))
    }

    /// 맥 좌표로 본 윈도우 변의 시작과 길이.
    private static func facing(_ screens: [CGRect], _ edge: Edge, _ shift: Double, _ guest: CGSize) -> (Double, Double) {
        let all = screens.reduce(CGRect.null) { $0.union($1) }, side = edge == .left || edge == .right
        let host = side ? all.height : all.width, length = max(side ? guest.height : guest.width, 1)
        return ((side ? all.midY : all.midX) + Board.limit(shift, host, length) - length / 2, length)
    }

    /// 돌아왔을 때 포인터를 놓을 자리(끝에서 조금 안쪽).
    static func point(on r: CGRect, edge: Edge, fraction f: Double) -> CGPoint {
        let x = r.minX + f * r.width, y = r.minY + f * r.height
        switch edge {
        case .right: return CGPoint(x: r.maxX - 3, y: y)
        case .left: return CGPoint(x: r.minX + 3, y: y)
        case .top: return CGPoint(x: x, y: r.minY + 3)
        case .bottom: return CGPoint(x: x, y: r.maxY - 3)
        case .off: return CGPoint(x: r.midX, y: r.midY)
        }
    }
}
