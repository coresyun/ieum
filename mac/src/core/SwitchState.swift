import Foundation

/// 윈도우 화면 안의 포인터 위치와 눌린 키를 계산한다. 화면이나 네트워크는 모른다.
struct SwitchState {
    /// 끝에서 이만큼(포인트) 더 밀어야 넘어간다.
    static let pushNeeded = 25.0

    var screen: (w: Int32, h: Int32)?
    /// 손대지 않고 들어갈 때 쓰는 쪽.
    var edge = Edge.right { didSet { sides = edge == .off ? [] : [edge]; pushSide = edge } }
    /// 맥 모니터가 맞닿아 있어서, 밀면 맥으로 돌아갈 수 있는 쪽들(맥에서 본 윈도우 쪽).
    var sides: Set<Edge> = [.right]
    /// 지금 밀고 있는(마지막으로 민) 쪽.
    private(set) var pushSide = Edge.right
    /// 윈도우 배율(1 = 100%). 배율을 키운 화면에서도 마우스가 맥과 같은 속도로 보이게 한다.
    var scale = 1.0
    private(set) var remote = false
    private(set) var keys: Set<UInt16> = []
    private(set) var buttons: Set<UInt8> = []
    private var pos: (x: Double, y: Double)?          // 0~1
    private(set) var push = 0.0
    /// 왼쪽 버튼만 누른 채임(파일을 끌고 있을 수 있음).
    var holding: Bool { buttons == [1] }
    /// 파일을 끌고 있어서 버튼을 누른 채로도 맥으로 돌아갈 수 있음.
    var dragging = false
    var wantsBack: Bool { push >= Self.pushNeeded && (buttons.isEmpty || dragging && holding) }

    private var maxX: Double { Double(max((screen?.w ?? 2) - 1, 1)) }
    private var maxY: Double { Double(max((screen?.h ?? 2) - 1, 1)) }

    /// 맥 쪽 끝을 따라 몇 % 자리인지(돌아올 때 높이를 맞춤).
    var fraction: Double {
        let p = pos ?? (0.5, 0.5)
        return pushSide == .top || pushSide == .bottom ? p.x : p.y
    }

    /// e쪽 변을 따라 몇 % 자리인지(지금 미는 쪽과 상관없이).
    func along(_ e: Edge) -> Double { let p = pos ?? (0.5, 0.5); return e == .top || e == .bottom ? p.x : p.y }

    private var coordinates: (x: UInt16, y: UInt16) {
        let p = pos ?? (0.5, 0.5)
        return (UInt16((p.x * 65535).rounded()), UInt16((p.y * 65535).rounded()))
    }

    /// fraction이 있으면 화면 끝으로(side 쪽, 없으면 edge), nil이면 단축키로 들어간다(마지막 자리, 처음엔 가운데). carrying이면 왼쪽 버튼을 누른 채 파일을 끌고 들어간다.
    mutating func enter(at fraction: Double?, side: Edge? = nil, carrying: Bool = false) -> [Msg] {
        remote = true; push = 0; keys = []; buttons = carrying ? [1] : []; dragging = carrying
        if let f = fraction {
            pushSide = side ?? edge
            switch pushSide {
            case .right: pos = (0, f)
            case .left: pos = (1, f)
            case .top: pos = (f, 1)
            case .bottom: pos = (f, 0)
            case .off: break
            }
        }
        if pos == nil { pos = (0.5, 0.5) }
        let c = coordinates
        return [.enter(x: c.x, y: c.y)]
    }

    mutating func leave() -> [Msg] {
        remote = false; keys = []; buttons = []; dragging = false
        return [.leave]
    }

    mutating func move(dx: Double, dy: Double) -> (msgs: [Msg], returnToMac: Bool) {
        let p = pos ?? (0.5, 0.5)
        let x = p.x * maxX + dx * scale, y = p.y * maxY + dy * scale
        pos = (min(max(x, 0), maxX) / maxX, min(max(y, 0), maxY) / maxY)
        func over(_ e: Edge) -> Double { switch e { case .right: -x; case .left: x - maxX; case .top: y - maxY; case .bottom: -y; case .off: 0 } }
        let inward: Bool
        switch pushSide { case .right: inward = dx > 0; case .left: inward = dx < 0; case .top: inward = dy < 0; case .bottom: inward = dy > 0; case .off: inward = true }
        if let e = sides.filter({ over($0) > 0 }).max(by: { over($0) < over($1) }) {
            if e != pushSide { push = 0; pushSide = e }
            push += over(e) / scale
        } else if inward || sides.isEmpty { push = 0 }
        let c = coordinates
        return ([.mouseMove(x: c.x, y: c.y)], wantsBack)
    }

    /// 윈도우에 누름을 보낸 키만 뗌을 보낸다. 빈 값이면 맥에서 눌린 키라는 뜻.
    mutating func key(usage: UInt16, down: Bool) -> [Msg] {
        guard remote else { return [] }
        if down { keys.insert(usage) } else if keys.remove(usage) == nil { return [] }
        return [.key(usage: usage, down: down)]
    }

    mutating func button(_ b: UInt8, down: Bool) -> [Msg] {
        guard remote else { return [] }
        if down { buttons.insert(b) } else if buttons.remove(b) == nil { return [] }
        if !holding { dragging = false }
        return [.button(b, down: down)]
    }
}
