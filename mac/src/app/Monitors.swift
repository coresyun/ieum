import AppKit
import SystemConfiguration

/// 양쪽 모니터 현황을 모아 메뉴 그림에 주고, 이 맥의 현황을 상대에게 알린다. 메인 스레드에서만 쓴다.
final class Monitors: NSObject {
    let view = BoardView(frame: NSRect(x: 0, y: 0, width: 320, height: 100))
    private let link: Link
    private var mine = Displays(list: [])
    private var peer: Displays?
    private var place = Place(edge: .right)
    private var at: CGRect?                        // 지금 마우스가 있는 맥 모니터
    private var remote = false, connected = false
    private var peerKnows = false                  // 상대가 이 소식을 아는 버전인지(0.3은 모르는 신호를 받으면 끊는다)

    init(link: Link) {
        self.link = link
        super.init()
        if let d = UserDefaults.standard.data(forKey: "peerDisplays"), case .displays(let p)? = try? Msg.decode(d) { peer = p }
        NotificationCenter.default.addObserver(self, selector: #selector(changed), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        changed()
    }

    func setConnected(_ on: Bool) { connected = on; peerKnows = false; changed() }
    func setRemote(_ on: Bool) { remote = on; changed() }
    func setPlace(_ p: Place) {
        let slid = p.shift != place.shift
        place = p
        if slid, peerKnows { link.send(shift) }
        changed()
    }
    private var shift: Msg { .shift(Int32(place.shift.rounded())) }
    func setPointer(_ r: CGRect) { at = r; changed() }

    /// 0.3 윈도우는 전체 크기만 알려 준다.
    func receive(width: Int32, height: Int32) {
        guard !peerKnows, width > 0, height > 0 else { return }
        peer = Displays(list: [Monitor(x: 0, y: 0, w: width, h: height, name: "윈도우")])
        changed()
    }

    func receive(_ d: Displays) {
        peer = d
        UserDefaults.standard.set(Msg.displays(d).encode(), forKey: "peerDisplays")
        if !peerKnows { peerKnows = true; link.send(shift); link.send(.displays(mine)) }
        changed()
    }

    @objc private func changed() {
        let now = Self.read(edge: place.edge, at: at, remote: remote)
        if now != mine, !now.list.isEmpty { mine = now; if peerKnows { link.send(.displays(now)) } }
        guard !mine.list.isEmpty else { return }
        view.show(place, macs: mine.list.count) { [mine, peer, connected] p in
            var host = mine
            host.edge = Self.side[p.edge] ?? 0
            return .make(host: host, guest: peer, hostName: "맥", guestName: "윈도우", linked: connected, hostAway: false, shift: p.shift)
        }
    }

    private static let side: [Edge: UInt8] = [.left: 1, .right: 2, .top: 3, .bottom: 4]

    private static func read(edge: Edge, at: CGRect?, remote: Bool) -> Displays {
        let builtIn = SCDynamicStoreCopyComputerName(nil, nil) as String? ?? "맥"      // 시스템 설정에 저장된 이 맥의 이름
        let all = NSScreen.screens.prefix(Displays.maxCount).compactMap { s -> (CGRect, String)? in
            guard let n = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
            let r = CGDisplayBounds(n.uint32Value)
            guard r.width >= 1, r.height >= 1 else { return nil }
            return (r, CGDisplayIsBuiltin(n.uint32Value) != 0 ? builtIn : s.localizedName)
        }
        return Displays(edge: side[edge] ?? 0, active: remote ? Displays.none : UInt8(all.firstIndex { $0.0 == at } ?? 0), scale: 100,
                        list: all.map { Monitor(x: Int32($0.0.minX), y: Int32($0.0.minY), w: Int32($0.0.width), h: Int32($0.0.height), name: $0.1) })
    }
}

/// 메뉴 맨 위의 모니터 배치 그림. 윈도우를 끌어 맥의 왼쪽·오른쪽·위·아래에 놓고, 붙인 채로 밀어 높이를 맞춘다.
final class BoardView: NSView {
    private static let side: CGFloat = 14, pad: CGFloat = 14, tallest: CGFloat = 170
    /// 사용자가 끌어다 새 자리에 놓음.
    var onPlace: ((Place) -> Void)?
    private(set) var board = Board(boxes: [], w: 1, h: 1)
    private(set) var place = Place(edge: .right)
    private var macs = 0                            // 앞에서부터 맥 모니터 수. 나머지가 윈도우
    private var layout: (Place) -> Board = { _ in Board(boxes: [], w: 1, h: 1) }
    private var drawn: [NSRect] = []                // 지금 그려진 자리(움직이는 중일 수 있음)
    private var drag: Drag?
    private var timer: Timer?

    private struct Drag { let from: NSPoint, mac: NSRect, windows: NSRect, boxes: [NSRect], scale: CGFloat; var offset = CGSize.zero, moved = false, to: Place, slot: Board }

    func show(_ p: Place, macs n: Int, _ make: @escaping (Place) -> Board) {
        let b = make(p)
        layout = make
        guard b != board || p != place || n != macs else { return }
        if n != macs || b.boxes.count != board.boxes.count { drag = nil; drawn = [] }
        macs = n; place = p; board = b
        if var d = drag { d.slot = make(d.to); drag = d }
        else { setFrameSize(NSSize(width: frame.width, height: CGFloat(b.h) * scale(b) + Self.pad * 2 + 12)) }
        setAccessibilityLabel(b.boxes.map { "\($0.name) \($0.size)\($0.on ? " 사용 중" : "")" }.joined(separator: ", "))
        if timer == nil { drawn = goal }
        needsDisplay = true
    }

    /// 메뉴 폭이 넓어져도 그림 크기는 처음 폭(320)을 기준으로 둔다. 끄는 동안에는 메뉴 높이를 그대로 두고 그 안에 맞춘다.
    private func scale(_ b: Board) -> CGFloat {
        min((320 - Self.side * 2 - Self.pad * 2) / CGFloat(b.w), (drag == nil ? Self.tallest : bounds.height - Self.pad * 2 - 12) / CGFloat(b.h))
    }

    private func rects(_ b: Board) -> [NSRect] {
        let k = scale(b), ox = bounds.midX - CGFloat(b.w) * k / 2, oy = bounds.midY - CGFloat(b.h) * k / 2
        return b.boxes.map { NSRect(x: ox + CGFloat($0.x) * k, y: oy + CGFloat($0.y) * k, width: max(4, CGFloat($0.w) * k - 2), height: max(4, CGFloat($0.h) * k - 2)) }
    }

    /// 상자들이 가야 할 자리. 끄는 동안 윈도우는 손을 따라오고 맥은 비켜난다.
    private var goal: [NSRect] {
        guard let d = drag, d.moved else { return rects(board) }
        // 상자가 그림 밖으로 나가 잘리지 않게 한다
        let area = bounds.insetBy(dx: Self.side + 4, dy: 10)
        let x = min(max(d.offset.width, area.minX - d.windows.minX), area.maxX - d.windows.maxX), y = min(max(d.offset.height, area.minY - d.windows.minY), area.maxY - d.windows.maxY)
        return rects(d.slot).enumerated().map { $0 < macs ? $1 : d.boxes[$0].offsetBy(dx: x, dy: y) }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        autoresizingMask = [.width]
        setAccessibilityElement(true); setAccessibilityRole(.image)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func setFrameSize(_ s: NSSize) { super.setFrameSize(s); if timer == nil { drawn = goal } }
    /// 끄는 도중에 메뉴가 닫히면 없던 일로 한다.
    override func viewDidMoveToWindow() { if window == nil { drag = nil; stop() } }

    // MARK: 끌기

    /// 누른 뒤에는 메뉴보다 먼저 신호를 받는다. 메뉴에 맡기면 손을 뗀 것을 놓칠 때가 있다.
    override func mouseDown(with e: NSEvent) {
        grab(convert(e.locationInWindow, from: nil))
        while drag != nil, let w = window {
            let n = w.nextEvent(matching: [.leftMouseDragged, .leftMouseUp], until: Date(timeIntervalSinceNow: 0.5), inMode: .eventTracking, dequeue: true)
            if n?.type == .leftMouseDragged { pull(convert(n!.locationInWindow, from: nil)) }
            else if n != nil || NSEvent.pressedMouseButtons & 1 == 0 {
                drop()
                if let n { NSApp.postEvent(n, atStart: true) }      // 메뉴에도 알려야 놓은 뒤에 닫히지 않는다
            }
        }
    }

    func grab(_ p: NSPoint) {
        let r = rects(board), w = r.dropFirst(macs)
        guard w.contains(where: { $0.contains(p) }) else { return }
        func whole(_ l: ArraySlice<NSRect>) -> NSRect { l.reduce(.null) { $0.union($1) } }
        drag = Drag(from: p, mac: whole(r.prefix(macs)), windows: whole(w), boxes: r, scale: scale(board), to: place, slot: board)
    }

    func pull(_ p: NSPoint) {
        guard var d = drag else { return }
        d.offset = CGSize(width: p.x - d.from.x, height: p.y - d.from.y)
        if !d.moved, hypot(d.offset.width, d.offset.height) < 3 { return }
        d.moved = true
        d.to = Self.target(windows: d.windows.offsetBy(dx: d.offset.width, dy: d.offset.height), mac: d.mac, scale: d.scale)
        d.slot = layout(d.to)
        drag = d
        NSCursor.closedHand.set()
        run()
    }

    func drop() {
        guard let d = drag else { return }
        drag = nil
        guard d.moved else { return }
        NSCursor.arrow.set()
        let held = drawn
        if d.to != place { onPlace?(d.to) }
        if held.count == board.boxes.count { drawn = held }        // 놓은 자리에서부터 제자리로 들어간다
        run()
    }

    /// 끌고 있는 자리에서 가장 가까운 놓을 자리. 가운데나 끝선이 맞을 만하면 붙인다.
    static func target(windows w: NSRect, mac m: NSRect, scale k: CGFloat) -> Place {
        let dx = w.midX - m.midX, dy = w.midY - m.midY, side = abs(dx) / (w.width + m.width) >= abs(dy) / (w.height + m.height)
        let edge: Edge = side ? (dx < 0 ? .left : .right) : (dy < 0 ? .top : .bottom)
        let a = side ? m.height : m.width, b = side ? w.height : w.width, slide = side ? dy : dx, flush = abs(a - b) / 2
        let snap = [0, flush, -flush].min { abs($0 - slide) < abs($1 - slide) }!
        return Place(edge: edge, shift: Board.limit(Double((abs(snap - slide) < 6 ? snap : slide) / k), Double(a / k), Double(b / k)).rounded())
    }

    /// 상자들을 가야 할 자리로 부드럽게 옮긴다. 다 오면 멈춘다.
    private func run() {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { drawn = goal; needsDisplay = true; return }
        guard timer == nil else { return }
        let t = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] _ in self?.step() }
        timer = t
        RunLoop.main.add(t, forMode: .common)       // 메뉴가 열려 있는 동안에도 돈다
        step()
    }

    private func stop() { timer?.invalidate(); timer = nil; drawn = goal; needsDisplay = true }

    private func step() {
        let to = goal
        if drawn.count != to.count { drawn = to }
        var far: CGFloat = 0
        for i in to.indices {
            let k: CGFloat = i >= macs && drag != nil ? 1 : 0.25      // 잡은 상자는 손에 붙어 있다
            func go(_ a: CGFloat, _ b: CGFloat) -> CGFloat { far = max(far, abs(b - a) * (1 - k)); return a + (b - a) * k }
            drawn[i] = NSRect(x: go(drawn[i].minX, to[i].minX), y: go(drawn[i].minY, to[i].minY), width: go(drawn[i].width, to[i].width), height: go(drawn[i].height, to[i].height))
        }
        needsDisplay = true
        if far < 0.2 { stop() }
    }

    // MARK: 그리기

    override func draw(_ dirty: NSRect) {
        NSColor.quaternarySystemFill.setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: Self.side, dy: 6), xRadius: 10, yRadius: 10).fill()
        guard drawn.count == board.boxes.count else { return }
        let held = drag?.moved == true
        if held, let slot = drag?.slot {
            for r in rects(slot).dropFirst(macs) { outline(r, 1.5) { $0.setLineDash([4, 3], count: 2, phase: 0); NSColor.systemBlue.setStroke() } }
        }
        for (i, b) in board.boxes.enumerated() {
            let r = drawn[i], up = held && i >= macs, blue = up || b.on && !held
            if up { NSGraphicsContext.saveGraphicsState(); let s = NSShadow(); s.shadowBlurRadius = 8; s.shadowOffset = NSSize(width: 0, height: -3); s.shadowColor = .black.withAlphaComponent(0.25); s.set() }
            if b.linked || up {
                NSColor.controlBackgroundColor.setFill(); shape(r, blue ? 2 : 1.5).fill()
                if up { NSGraphicsContext.restoreGraphicsState() }
                if b.on && !held { NSColor.systemBlue.withAlphaComponent(0.12).setFill(); shape(r, 2).fill() }
            }
            outline(r, blue ? 2 : 1.5) {
                if !b.linked && !up { $0.setLineDash([4, 3], count: 2, phase: 0) }
                (blue ? NSColor.systemBlue : .tertiaryLabelColor).setStroke()
            }
            label(b, r)
        }
    }

    private func shape(_ r: NSRect, _ line: CGFloat) -> NSBezierPath {
        let p = NSBezierPath(roundedRect: r.insetBy(dx: line / 2, dy: line / 2), xRadius: min(5, r.height / 3), yRadius: min(5, r.height / 3))
        p.lineWidth = line
        return p
    }
    private func outline(_ r: NSRect, _ line: CGFloat, _ style: (NSBezierPath) -> Void) { let p = shape(r, line); style(p); p.stroke() }

    private func label(_ b: Board.Box, _ r: NSRect) {
        guard r.height >= 18, r.width >= 24 else { return }
        let room = r.width - 6
        func fit(_ s: String, _ from: CGFloat, _ to: CGFloat, _ w: NSFont.Weight, _ c: NSColor) -> NSAttributedString {
            var size = from
            while true {
                let t = NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: size, weight: w), .foregroundColor: c])
                if t.size().width <= room || size <= to { return t }
                size -= 0.5
            }
        }
        let name = fit(b.name, 12, 10, .semibold, b.linked ? .labelColor : .secondaryLabelColor), size = fit(b.size, 11, 8.5, .regular, .secondaryLabelColor)
        let two = !b.size.isEmpty && r.height >= 36 && size.size().width <= room
        draw(name, r, two ? -8 : 0)
        if two { draw(size, r, 8) }
    }

    /// 글자의 실제 높이(대문자·숫자 키) 가운데가 상자 가운데 + dy에 오게 쓴다.
    private func draw(_ t: NSAttributedString, _ r: NSRect, _ dy: CGFloat) {
        let f = t.attribute(.font, at: 0, effectiveRange: nil) as! NSFont, w = min(t.size().width, r.width - 6)
        let base = r.midY + dy + f.capHeight / 2
        t.draw(with: NSRect(x: r.midX - w / 2, y: base - f.ascender, width: w + 0.5, height: f.ascender - f.descender), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}
