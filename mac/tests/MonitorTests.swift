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
    mon.setRemote(false); mon.setPlace(Place(edge: .left, shift: 120))
    check(waitFor(3) { p.has("edge=1 active=0") } != nil, "monitors: edge change told")
    check(p.has("MSG Shift 120"), "monitors: shift told \(p.out)")
    dragTests(mon.view)
    let sent = p.out.components(separatedBy: "MSG Displays").count
    mon.setPlace(Place(edge: .left, shift: 120)); waitFor(0.5) { false }
    check(p.out.components(separatedBy: "MSG Displays").count == sent, "monitors: nothing sent when unchanged")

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
        check(placed.last == Place(edge: e), "drag: to \(e) \(placed)")
    }
    let n = placed.count
    send(.leftMouseDown, grab); send(.leftMouseDragged, NSPoint(x: 300, y: 10)); v.removeFromSuperview(); send(.leftMouseUp, grab)
    check(placed.count == n, "drag: closing the menu cancels")

    // 밀기와 붙이기: 맥 100×100, 윈도우 60×40, 1칸 = 10
    let m = NSRect(x: 0, y: 0, width: 100, height: 100)
    func t(_ x: CGFloat, _ y: CGFloat) -> Place { BoardView.target(windows: NSRect(x: x - 30, y: y - 20, width: 60, height: 40), mac: m, scale: 0.1) }
    check(t(140, 53) == Place(edge: .right) && t(140, 47) == Place(edge: .right), "drag: snaps to the middle")
    check(t(140, 65) == Place(edge: .right, shift: 150) && t(-60, 36) == Place(edge: .left, shift: -140), "drag: slides along the side")
    check(t(140, 78) == Place(edge: .right, shift: 300) && t(140, 24) == Place(edge: .right, shift: -300), "drag: snaps to flush edges")
    check(t(140, 109) == Place(edge: .right, shift: 590) && t(70, -60) == Place(edge: .top, shift: 200), "drag: far along, top")
}
