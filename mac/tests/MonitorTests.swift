import AppKit

/// 앱이 쓰는 Monitors를 실제 연결에 붙여, 양쪽이 모니터 현황을 주고받는지 본다.
func monitorTests() {
    _ = startLog()
    UserDefaults.standard.removeObject(forKey: "peerDisplays")
    let m = MacSide(port: 48133), data = tempDir()      // 파일 검사(48131)와 동시에 돌아도 엇갈리지 않게 따로
    let mon = Monitors(link: m.link)
    m.link.onState = { [unowned m] s in m.states.append(s); mon.setConnected(m.connected) }
    m.link.onMsg = { s in
        if case .screenInfo(let w, let h) = s { mon.receive(width: w, height: h) }
        if case .displays(let d) = s { mon.receive(d) }
        if case .canPlace = s { mon.receivePlaces() }
    }
    let screens = NSScreen.screens.count
    func guest() -> [Board.Box] { mon.view.board.boxes.filter { $0.name.hasPrefix("윈도우") } }
    check(screens > 0, "monitors: this mac has a screen")
    check(mon.view.board.boxes.count == screens + 1 && guest().first?.linked == false, "monitors: unknown windows shown as not connected")

    // 0.4끼리: 서로 알려 주고, 바뀌면 다시 알린다
    let p = paired(m, data)
    check(waitFor(3) { guest().count == 2 } != nil, "monitors: windows list on mac \(mon.view.board.boxes)")
    check(guest().allSatisfy { $0.linked }, "monitors: linked")
    check(waitFor(3) { p.has("MSG Displays edge=2 active=0 count=\(screens)") } != nil, "monitors: mac list on windows \(p.out)")
    mon.setRemote(true)
    check(waitFor(3) { p.has("active=255") } != nil && guest().first?.on == true, "monitors: pointer moved to windows")
    check(waitFor(3) { p.has("MSG Place ") } != nil && p.has("MSG Shift "), "monitors: place told \(p.out)")
    mon.setRemote(false); mon.setPlace(Place(edge: .left))
    check(waitFor(3) { p.has("edge=1 active=0") } != nil, "monitors: edge change told")
    let f = mon.view.frameNow
    check(waitFor(3) { p.has("MSG Place \(Int(f.minX.rounded())) \(Int(f.minY.rounded())) \(Int(f.width.rounded())) \(Int(f.height.rounded()))") } != nil && f.maxX <= 0.5, "monitors: new place told \(f) \(p.out)")
    dragTests(mon.view)
    let sent = p.out.components(separatedBy: "MSG Displays").count
    let places = p.out.components(separatedBy: "MSG Place").count
    mon.setPlace(Place(edge: .left)); waitFor(0.5) { false }
    check(p.out.components(separatedBy: "MSG Displays").count == sent && p.out.components(separatedBy: "MSG Place").count == places, "monitors: nothing sent when unchanged")

    // 끊겨도 마지막 모습은 남고, 앱을 다시 켜도 기억한다
    p.end()
    check(waitFor(4) { !m.connected } != nil && guest().count == 2 && guest().allSatisfy { !$0.linked }, "monitors: shape kept after drop")
    check(Monitors(link: m.link).view.board.boxes.count == screens + 2, "monitors: remembered")

    // 0.3 윈도우: 이 소식을 모르므로 보내면 끊긴다 → 보내지 않는다
    let old = Probe.peer(m, data, ["--old"])
    check(waitFor(8) { m.connected && guest().first?.size == "1080×1920" && guest().count == 1 } != nil, "monitors: old windows as one box \(mon.view.board.boxes)")
    mon.setRemote(true); mon.setRemote(false); waitFor(0.5) { false }
    check(m.connected && !old.has("MSG Displays"), "monitors: old windows is not told")
    old.end()
    check(waitFor(4) { !m.connected } != nil, "monitors: old gone")

    // 0.6 윈도우: 자리를 통째로 받을 줄 모르므로 보내면 끊긴다 → 쪽과 민 거리만 알린다
    let six = Probe.peer(m, data, ["--v6"])
    check(waitFor(8) { m.connected && six.has("MSG Displays") } != nil, "monitors: 0.6 windows connects")
    mon.setPlace(Place(edge: .top)); waitFor(1) { false }
    check(m.connected && six.has("MSG Shift") && six.has("edge=3") && !six.has("MSG Place"), "monitors: 0.6 windows gets side and shift only \(six.out)")
    six.end()
    check(waitFor(4) { !m.connected } != nil, "monitors: 0.6 gone")
    mon.setPlace(Place(edge: .left))

    // 나중 버전의 모르는 소식이 와도 끊기지 않는다
    let next = Probe.peer(m, data, ["--later"])
    check(waitFor(8) { m.connected && guest().count == 2 } != nil, "monitors: next version connects")
    waitFor(1) { false }
    check(m.connected, "monitors: unknown news keeps link \(m.lastReason ?? "")")
    next.end(); m.link.stop()
    UserDefaults.standard.removeObject(forKey: "peerDisplays")
}

/// 메뉴 그림에서 윈도우를 끄는 동작. 실제 마우스는 움직이지 않고 누름·끌기·뗌을 그림에 바로 넣는다.
private func dragTests(_ v: BoardView) {
    var placed: [Place] = []
    v.onPlace = { placed.append($0) }
    let w = NSWindow(contentRect: v.frame, styleMask: .borderless, backing: .buffered, defer: false)
    w.contentView!.addSubview(v)
    let macs = NSScreen.screens.count
    func boxes() -> [Board.Box] { v.board.boxes }
    func center(_ b: ArraySlice<Board.Box>) -> NSPoint {
        let k = min((320 - 56) / v.board.w, 170 / v.board.h)
        let x = b.map(\.x).min()! + b.map { $0.x + $0.w }.max()!, y = b.map(\.y).min()! + b.map { $0.y + $0.h }.max()!
        return NSPoint(x: v.bounds.midX + (x - v.board.w) / 2 * k, y: v.bounds.midY + (y - v.board.h) / 2 * k)
    }
    func send(_ t: NSEvent.EventType, _ p: NSPoint) { switch t { case .leftMouseDown: v.grab(p); case .leftMouseDragged: v.pull(p); default: v.drop() } }
    let mac = center(boxes().prefix(macs)), grab = NSPoint(x: center(boxes().dropFirst(macs).prefix(1)).x, y: center(boxes().dropFirst(macs).prefix(1)).y)
    send(.leftMouseDown, grab); send(.leftMouseUp, grab)
    check(placed.isEmpty, "drag: a click changes nothing")
    send(.leftMouseDown, mac); send(.leftMouseDragged, NSPoint(x: mac.x + 80, y: mac.y)); send(.leftMouseUp, mac)
    check(placed.isEmpty, "drag: mac boxes do not move")
    let whole = center(boxes().dropFirst(macs))
    for (e, dx, dy) in [(Edge.right, 200.0, 0.0), (.top, 0, -200), (.bottom, 0, 200)] {
        send(.leftMouseDown, grab)
        let to = NSPoint(x: grab.x + mac.x - whole.x + dx, y: grab.y + mac.y - whole.y + dy)
        send(.leftMouseDragged, NSPoint(x: (grab.x + to.x) / 2, y: (grab.y + to.y) / 2)); send(.leftMouseDragged, to); send(.leftMouseUp, to)
        check(placed.last?.edge == e && placed.last?.spot != nil, "drag: to \(e) \(placed)")
    }
    let n = placed.count
    send(.leftMouseDown, grab); send(.leftMouseDragged, NSPoint(x: 300, y: 10)); v.removeFromSuperview(); send(.leftMouseUp, grab)
    check(placed.count == n, "drag: closing the menu cancels")

    // 큰 그림: 방향키로 조금씩, 모서리로 크기. 맥 모니터 둘(위 2752×1152, 아래 1680×1092)과 세로 윈도우
    let two = [CGRect(x: 0, y: 0, width: 2752, height: 1152), CGRect(x: 561, y: 1152, width: 1680, height: 1092)], win = CGSize(width: 1080, height: 1920)
    let big = BoardView(frame: NSRect(x: 0, y: 0, width: 640, height: 380), roomy: true)
    var at = Place(edge: .right), got: [Place] = []
    func show() {
        big.show(at, macs: 2, screens: two, guest: win) { p in
            let f = Layout.frame(p, screens: two, guest: win)
            return .make(host: sampleMac, guest: Displays(list: [Monitor(x: 0, y: 0, w: 1080, h: 1920, name: "윈도우")]), hostName: "맥", guestName: "윈도우", linked: true, hostAway: false, frame: (f.minX, f.minY, f.width, f.height))
        }
    }
    func spot(_ x: Double, _ y: Double, _ z: Double) -> Bool { got.last.flatMap(\.spot).map { abs($0.x - x) < 0.01 && abs($0.y - y) < 0.01 && abs($0.zoom - z) < 0.002 } ?? false }
    big.onPlace = { got.append($0); at = $0; show() }
    show()
    check(big.frameNow == CGRect(x: 2752, y: 0, width: 648, height: 1152), "arrange: starts fitted to the wide screen \(big.frameNow)")
    big.nudge(0, 1); check(got.count == 1 && got.last?.edge == .right && spot(2752, 1, 0.6), "arrange: arrow key moves one point \(got)")
    big.nudge(0, 10); check(spot(2752, 11, 0.6), "arrange: shift arrow moves ten")
    big.nudge(5, 0); check(got.count == 2, "arrange: cannot leave the side it sticks to")
    big.nudge(0, -11); check(spot(2752, 0, 0.6), "arrange: and back")
    guard let h = big.handle else { check(false, "arrange: has a size handle"); return }
    check(v.handle == nil, "arrange: no handle in the menu")
    let corner = NSPoint(x: h.midX, y: h.midY)
    big.grab(corner); big.pull(NSPoint(x: corner.x + 30, y: corner.y + 30)); big.drop()
    check(spot(2752, 0, 0.758), "arrange: corner makes it bigger, still stuck to the screen \(String(describing: got.last))")
    guard let h2 = big.handle else { check(false, "arrange: handle follows"); return }
    check(h2.midX > h.midX + 10, "arrange: handle moved with the corner")
    big.grab(NSPoint(x: h2.midX, y: h2.midY)); big.pull(NSPoint(x: h2.midX - 29, y: h2.midY - 29)); big.drop()
    check(spot(2752, 0, 0.6), "arrange: near the screen height it fits exactly \(String(describing: got.last))")
    let before = got.count
    big.grab(NSPoint(x: 5, y: 5)); big.pull(NSPoint(x: 80, y: 80)); big.drop()
    check(got.count == before, "arrange: empty space does nothing")
    check(Monitors.hint(big.frameNow, two, ["A", "B"]) == "A 오른쪽 끝 전체가 윈도우와 이어져요.", "hint: whole edge")
    check(Monitors.hint(CGRect(x: 2752, y: 300, width: 648, height: 1152), two, ["A", "B"]) == "A 오른쪽 끝의 맞닿은 부분이 윈도우와 이어져요.", "hint: part of an edge")
    check(Monitors.hint(CGRect(x: 2241, y: 1152, width: 614.25, height: 1092), two, ["A", "B"]) == "A 아래쪽, B 오른쪽 끝이 윈도우와 이어져요.", "hint: two screens")
}
