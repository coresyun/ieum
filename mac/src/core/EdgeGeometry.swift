import CoreGraphics

enum Edge: String, CaseIterable { case off, left, right, top, bottom }

/// 화면 끝 계산. 좌표는 맥 전체 화면 좌표(왼쪽 위가 0,0).
enum EdgeGeometry {
    static let corner = 8.0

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
