import AppKit
import SystemConfiguration

/// 양쪽 모니터 현황을 모아 메뉴 그림에 주고, 이 맥의 현황을 상대에게 알린다. 메인 스레드에서만 쓴다.
final class Monitors: NSObject {
    let view = BoardView(frame: NSRect(x: 0, y: 0, width: 320, height: 100))
    /// ‘모니터 배치’ 창에 넣는 큰 그림.
    let big = BoardView(frame: NSRect(x: 0, y: 0, width: 640, height: 380), roomy: true)
    /// 윈도우가 어느 모니터의 어느 쪽에 붙었는지 한 줄 설명.
    var onHint: ((String) -> Void)?
    private let link: Link
    private var mine = Displays(list: [])
    private var peer: Displays?
    private var place = Place(edge: .right)
    private var at: CGRect?                        // 지금 마우스가 있는 맥 모니터
    private var remote = false, connected = false
    private var peerKnows = false                  // 상대가 이 소식을 아는 버전인지(0.3은 모르는 신호를 받으면 끊는다)
    private var peerPlaces = false                 // 상대가 자리를 통째로 받을 줄 아는지(0.6까지는 모르는 신호를 받으면 끊는다)
    private var told: (shift: Int32, place: Msg?)? // 상대에게 마지막으로 알린 자리

    init(link: Link) {
        self.link = link
        super.init()
        if let d = UserDefaults.standard.data(forKey: "peerDisplays"), case .displays(let p)? = try? Msg.decode(d) { peer = p }
        NotificationCenter.default.addObserver(self, selector: #selector(changed), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        changed()
    }

    func setConnected(_ on: Bool) { connected = on; peerKnows = false; peerPlaces = false; told = nil; changed() }
    func setRemote(_ on: Bool) { remote = on; changed() }
    func setPlace(_ p: Place) { place = p; changed() }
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
        if !peerKnows { peerKnows = true; told = nil; link.send(.displays(mine)) }
        changed()
    }

    /// 상대가 자리를 통째로 받을 줄 안다고 알려 옴.
    func receivePlaces() { peerPlaces = true; changed() }

    /// 맥에서 본 윈도우 크기. 아직 모르면 흔한 크기로 본다.
    private var guest: CGSize {
        guard let p = peer, !p.list.isEmpty else { return CGSize(width: 1920, height: 1080) }
        let k = 100 / Double(max(p.scale, 1)), x = p.list.map { Double($0.x) }, y = p.list.map { Double($0.y) }
        return CGSize(width: (p.list.map { Double($0.x + $0.w) }.max()! - x.min()!) * k, height: (p.list.map { Double($0.y + $0.h) }.max()! - y.min()!) * k)
    }

    @objc private func changed() {
        var now = Self.read(at: at, remote: remote)
        if now.list.isEmpty { now = mine }
        guard !now.list.isEmpty else { return }
        let rects = now.list.map { CGRect(x: Double($0.x), y: Double($0.y), width: Double($0.w), height: Double($0.h)) }, guest = guest
        let g = Layout.frame(place, screens: rects, guest: guest), old = Layout.legacy(g, screens: rects)
        now.edge = old.edge
        if now != mine { mine = now; if peerKnows { link.send(.displays(now)) } }
        if peerKnows {
            let spot = peerPlaces ? Msg.place(x: Int32(g.minX.rounded()), y: Int32(g.minY.rounded()), w: Int32(g.width.rounded()), h: Int32(g.height.rounded())) : nil
            if told?.shift != old.shift { link.send(.shift(old.shift)) }
            if let m = spot, told?.place != m { link.send(m) }
            told = (old.shift, spot)
        }
        let make: (Place) -> Board = { [mine, peer, connected] p in
            let f = Layout.frame(p, screens: rects, guest: guest)
            return .make(host: mine, guest: peer, hostName: "맥", guestName: "윈도우", linked: connected, hostAway: false, frame: (f.minX, f.minY, f.width, f.height))
        }
        view.show(place, macs: mine.list.count, screens: rects, guest: guest, make)
        big.show(place, macs: mine.list.count, screens: rects, guest: guest, make)
        onHint?(Self.hint(g, rects, mine.list.map(\.name)))
    }

    static func hint(_ g: CGRect, _ screens: [CGRect], _ names: [String]) -> String {
        let word: [Edge: String] = [.left: "왼쪽", .right: "오른쪽", .top: "위쪽", .bottom: "아래쪽"]
        let on = Layout.touching(g, screens).map { t -> (String, Bool) in
            let side = t.side == .left || t.side == .right, r = t.screen
            let shared = side ? min(g.maxY, r.maxY) - max(g.minY, r.minY) : min(g.maxX, r.maxX) - max(g.minX, r.minX)
            let name = screens.firstIndex(of: r).flatMap { $0 < names.count ? names[$0] : nil } ?? "맥"
            return ("\(name) \(word[t.side] ?? "")", shared >= (side ? r.height : r.width) - 1 && shared >= (side ? g.height : g.width) - 1)
        }
        guard let first = on.first else { return "" }
        if on.count == 1 { return first.1 ? "\(first.0) 끝 전체가 윈도우와 이어져요." : "\(first.0) 끝의 맞닿은 부분이 윈도우와 이어져요." }
        return on.map(\.0).joined(separator: ", ") + " 끝이 윈도우와 이어져요."
    }

    private static func read(at: CGRect?, remote: Bool) -> Displays {
        let builtIn = SCDynamicStoreCopyComputerName(nil, nil) as String? ?? "맥"      // 시스템 설정에 저장된 이 맥의 이름
        let all = NSScreen.screens.prefix(Displays.maxCount).compactMap { s -> (CGRect, String)? in
            guard let n = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
            let r = CGDisplayBounds(n.uint32Value)
            guard r.width >= 1, r.height >= 1 else { return nil }
            return (r, CGDisplayIsBuiltin(n.uint32Value) != 0 ? builtIn : s.localizedName)
        }
        return Displays(edge: 0, active: remote ? Displays.none : UInt8(all.firstIndex { $0.0 == at } ?? 0), scale: 100,
                        list: all.map { Monitor(x: Int32($0.0.minX), y: Int32($0.0.minY), w: Int32($0.0.width), h: Int32($0.0.height), name: $0.1) })
    }
}

/// 모니터 배치 그림. 윈도우를 끌어 맥 모니터 어느 변에든 붙인다. 메뉴 맨 위에는 작게, ‘모니터 배치’ 창(roomy)에는 크게 넣고, 큰 그림에서는 모서리로 크기를 바꾸고 방향키로 조금씩 옮긴다.
final class BoardView: NSView {
    private static let side: CGFloat = 14, pad: CGFloat = 14, tallest: CGFloat = 170
    /// 사용자가 끌어다 새 자리에 놓음.
    var onPlace: ((Place) -> Void)?
    private(set) var board = Board(boxes: [], w: 1, h: 1)
    private(set) var place = Place(edge: .right)
    private var macs = 0                            // 앞에서부터 맥 모니터 수. 나머지가 윈도우
    private var screens: [CGRect] = [], guest = CGSize(width: 1920, height: 1080)
    private let roomy: Bool
    /// 지금 윈도우 상자(맥 좌표).
    var frameNow: CGRect { Layout.frame(place, screens: screens, guest: guest) }
    private var layout: (Place) -> Board = { _ in Board(boxes: [], w: 1, h: 1) }
    private var drawn: [NSRect] = []                // 지금 그려진 자리(움직이는 중일 수 있음)
    private var drag: Drag?
    private var timer: Timer?

    private struct Drag { let from: NSPoint, windows: NSRect, boxes: [NSRect], scale: CGFloat, start: CGRect, resize: Bool; var offset = CGSize.zero, moved = false, to: Place, slot: Board }

    func show(_ p: Place, macs n: Int, screens s: [CGRect], guest g: CGSize, _ make: @escaping (Place) -> Board) {
        let b = make(p)
        layout = make; screens = s; guest = g
        guard b != board || p != place || n != macs else { return }
        if n != macs || b.boxes.count != board.boxes.count { drag = nil; drawn = [] }
        macs = n; place = p; board = b
        if var d = drag { d.slot = make(d.to); drag = d }
        else if !roomy { setFrameSize(NSSize(width: frame.width, height: CGFloat(b.h) * scale(b) + Self.pad * 2 + 12)) }
        setAccessibilityLabel(b.boxes.map { "\($0.name) \($0.size)\($0.on ? " 사용 중" : "")" }.joined(separator: ", "))
        if timer == nil { drawn = goal }
        needsDisplay = true
    }

    /// 메뉴 폭이 넓어져도 그림 크기는 처음 폭(320)을 기준으로 둔다. 끄는 동안에는 메뉴 높이를 그대로 두고 그 안에 맞춘다. 큰 그림은 창에 맞춘다.
    private func scale(_ b: Board) -> CGFloat {
        if roomy { return min((bounds.width - 96) / CGFloat(b.w), (bounds.height - 72) / CGFloat(b.h), 0.3) }
        return min((320 - Self.side * 2 - Self.pad * 2) / CGFloat(b.w), (drag == nil ? Self.tallest : bounds.height - Self.pad * 2 - 12) / CGFloat(b.h))
    }

    private func rects(_ b: Board) -> [NSRect] {
        let k = scale(b), ox = bounds.midX - CGFloat(b.w) * k / 2, oy = bounds.midY - CGFloat(b.h) * k / 2
        return b.boxes.map { NSRect(x: ox + CGFloat($0.x) * k, y: oy + CGFloat($0.y) * k, width: max(4, CGFloat($0.w) * k - 2), height: max(4, CGFloat($0.h) * k - 2)) }
    }

    /// 상자들이 가야 할 자리. 끄는 동안 윈도우는 손을 따라오고 맥은 비켜난다. 크기를 바꾸는 동안에는 바뀔 모습을 바로 보여 준다.
    private var goal: [NSRect] {
        guard let d = drag, d.moved else { return rects(board) }
        if d.resize { return rects(d.slot) }
        // 상자가 그림 밖으로 나가 잘리지 않게 한다
        let area = bounds.insetBy(dx: Self.side + 4, dy: 10)
        let x = min(max(d.offset.width, area.minX - d.windows.minX), area.maxX - d.windows.maxX), y = min(max(d.offset.height, area.minY - d.windows.minY), area.maxY - d.windows.maxY)
        return rects(d.slot).enumerated().map { $0 < macs ? $1 : d.boxes[$0].offsetBy(dx: x, dy: y) }
    }

    /// 크기를 바꾸는 손잡이(윈도우 상자의 오른쪽 아래 모서리). 큰 그림에만 있다.
    var handle: NSRect? {
        guard roomy, drawn.count == board.boxes.count, drawn.count > macs else { return nil }
        let w = drawn.dropFirst(macs).reduce(NSRect.null) { $0.union($1) }
        return NSRect(x: w.maxX - 7, y: w.maxY - 7, width: 14, height: 14)
    }

    init(frame: NSRect, roomy: Bool = false) {
        self.roomy = roomy
        super.init(frame: frame)
        autoresizingMask = roomy ? [.width, .height] : [.width]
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
        let resize = handle?.insetBy(dx: -4, dy: -4).contains(p) ?? false
        guard resize || w.contains(where: { $0.contains(p) }) else { return }
        drag = Drag(from: p, windows: w.reduce(.null) { $0.union($1) }, boxes: r, scale: scale(board), start: frameNow, resize: resize, to: place, slot: board)
    }

    func pull(_ p: NSPoint) {
        guard var d = drag else { return }
        d.offset = CGSize(width: p.x - d.from.x, height: p.y - d.from.y)
        if !d.moved, hypot(d.offset.width, d.offset.height) < 3 { return }
        d.moved = true
        let dx = Double(d.offset.width / d.scale), dy = Double(d.offset.height / d.scale), near = Double(8 / d.scale), g: CGRect
        var zoom = Double(d.start.width) / max(Double(guest.width), 1)
        if d.resize {
            // 가로와 세로로 끈 만큼의 평균으로 배율을 정한다(비율은 그대로)
            zoom = Layout.snapZoom(((d.start.width + dx) / guest.width + (d.start.height + dy) / guest.height) / 2, frame: d.start, guest: guest, screens: screens, within: near)
            g = Layout.resized(d.start, zoom: zoom, guest: guest, screens: screens)
        } else {
            g = Layout.settle(d.start.offsetBy(dx: dx, dy: dy), screens: screens, snap: near)
        }
        d.to = Place(edge: Layout.side(g, screens) ?? .right, spot: Spot(x: g.minX, y: g.minY, zoom: zoom))
        d.slot = layout(d.to)
        drag = d
        (d.resize ? NSCursor.crosshair : NSCursor.closedHand).set()
        run()
    }

    /// 방향키: 1칸씩(Shift는 10칸씩) 옮긴다. 붙은 변을 따라서만 움직인다.
    override var acceptsFirstResponder: Bool { roomy }
    override func keyDown(with e: NSEvent) {
        let step = e.modifierFlags.contains(.shift) ? 10.0 : 1.0
        switch e.keyCode {
        case 123: nudge(-step, 0)
        case 124: nudge(step, 0)
        case 125: nudge(0, step)
        case 126: nudge(0, -step)
        default: super.keyDown(with: e)
        }
    }
    func nudge(_ dx: Double, _ dy: Double) {
        guard drag == nil, !screens.isEmpty else { return }
        let now = frameNow, g = Layout.settle(now.offsetBy(dx: dx, dy: dy), screens: screens)
        if g != now { onPlace?(Place(edge: Layout.side(g, screens) ?? .right, spot: Spot(x: g.minX, y: g.minY, zoom: Double(now.width) / max(Double(guest.width), 1)))) }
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
            // 큰 그림에서는 옮길 수 있는 윈도우 상자만 파랗게 한다(마우스가 있는 모니터 표시는 메뉴 그림에만)
            let r = drawn[i], up = held && i >= macs, lit = b.on && !held && !roomy, blue = up || lit || roomy && i >= macs
            if up { NSGraphicsContext.saveGraphicsState(); let s = NSShadow(); s.shadowBlurRadius = 8; s.shadowOffset = NSSize(width: 0, height: -3); s.shadowColor = .black.withAlphaComponent(0.25); s.set() }
            if b.linked || up {
                NSColor.controlBackgroundColor.setFill(); shape(r, blue ? 2 : 1.5).fill()
                if up { NSGraphicsContext.restoreGraphicsState() }
                if lit || roomy && i >= macs && !up { NSColor.systemBlue.withAlphaComponent(0.12).setFill(); shape(r, 2).fill() }
            }
            outline(r, blue ? 2 : 1.5) {
                if !b.linked && !up { $0.setLineDash([4, 3], count: 2, phase: 0) }
                (blue ? NSColor.systemBlue : .tertiaryLabelColor).setStroke()
            }
            label(b, r)
        }
        if let h = handle {
            let dot = NSBezierPath(ovalIn: h.insetBy(dx: 2, dy: 2))
            NSColor.white.setFill(); dot.fill()
            dot.lineWidth = 2; NSColor.systemBlue.setStroke(); dot.stroke()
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
