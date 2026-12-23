import CoreGraphics
import Foundation

private final class FakeCursor: CursorControl {
    var held = false, releasedAt: CGPoint?
    func hold() { held = true; releasedAt = nil }
    func keep(_ p: CGPoint) {}
    func release(at p: CGPoint?) { held = false; releasedAt = p }
}

private let one = [CGRect(x: 0, y: 0, width: 1512, height: 982)]

private final class Rig {
    var sent: [Msg] = [], blocked: [Blocked] = [], remote: [Bool] = []
    let cursor = FakeCursor()
    var s: Switcher!
    var secure = false, buttons = false, screens = one
    init(edge: Edge = .right) {
        s = Switcher(send: { [unowned self] in sent.append($0) }, cursor: cursor)
        s.place = Place(edge: edge)
        s.secureInput = { [unowned self] in secure }
        s.buttonsDown = { [unowned self] in buttons }
        s.screens = { [unowned self] in screens }
        s.onBlocked = { [unowned self] in blocked.append($0) }
        s.onRemote = { [unowned self] in remote.append($0) }
        s.setConnected(true)
        s.setScreen(width: 1080, height: 1920)
    }
    func key(_ code: Int, _ down: Bool, _ flags: CGEventFlags = [], rep: Bool = false) -> Bool {
        let e = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: down)!
        e.flags = flags
        if rep { e.setIntegerValueField(.keyboardEventAutorepeat, value: 1) }
        return s.handle(down ? .keyDown : .keyUp, e)
    }
    func mod(_ code: Int, raw: UInt64) -> Bool {
        let e = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: true)!
        e.type = .flagsChanged; e.flags = CGEventFlags(rawValue: raw)
        return s.handle(.flagsChanged, e)
    }
    func move(_ dx: Int, _ dy: Int, at p: CGPoint = CGPoint(x: 700, y: 400), type: CGEventType = .mouseMoved) -> Bool {
        let e = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: .left)!
        e.setIntegerValueField(.mouseEventDeltaX, value: Int64(dx)); e.setIntegerValueField(.mouseEventDeltaY, value: Int64(dy))
        return s.handle(type, e)
    }
    func click(_ type: CGEventType, _ number: Int64 = 0) -> Bool {
        let e = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: .zero, mouseButton: .left)!
        e.setIntegerValueField(.mouseEventButtonNumber, value: number)
        return s.handle(type, e)
    }
    func hotkey() -> Bool { let r = key(13, true, [.maskControl, .maskAlternate]); return key(13, false) || r }
}

private func near(_ a: UInt16, _ b: Int, _ tol: Int) -> Bool { abs(Int(a) - b) <= tol }

func switchTests() {
    carryTests(); keyMapTests(); edgeTests(); stateTests(); switcherTests()
}

/// 파일을 끌고 넘어가고 넘어오기.
private func carryTests() {
    let edge = CGPoint(x: 1511, y: 491), offer = Msg.dragOffer(id: 5, items: [DragItem(name: "a", dir: false)])
    func rig(_ files: Bool = true) -> (Rig, () -> [String]) {
        let r = Rig(); var log: [String] = []
        r.buttons = true
        r.s.dragged = { files ? offer : nil }
        r.s.onPress = { log.append("press") }; r.s.onCarryOut = { log.append("out") }; r.s.onCarryEnd = { log.append("end") }
        r.s.onCarryIn = { id, items, p in log.append("in \(id) \(items.count) \(p != nil)") }
        r.s.receive(.canFiles)
        return (r, { log })
    }
    let (a, la) = rig()
    check(a.click(.leftMouseDown) && la() == ["press"], "press on mac is noticed")
    check(a.move(20, 0, at: edge, type: .leftMouseDragged) && !a.s.remote, "light touch with a file stays")
    check(!a.move(20, 0, at: edge, type: .leftMouseDragged) && a.s.remote && la() == ["press", "out"], "carries the file out")
    if case .enter? = a.sent.last { check(a.sent.count == 2 && a.sent[0] == offer, "offer goes before enter \(a.sent)") } else { check(false, "enter after offer") }
    a.sent = []
    _ = a.move(300, 0, type: .leftMouseDragged); check(a.s.remote, "keeps dragging on windows")
    check(!a.click(.leftMouseUp) && a.sent.last == .button(1, down: false) && !a.sent.contains(.button(1, down: true)), "letting go drops on windows \(a.sent)")
    check(la() == ["press", "out", "end"], "mac drag is cleaned up after the drop \(la())")
    a.sent = []; _ = a.move(-400, 0); check(!a.s.remote && a.sent.last == .leave && !a.sent.contains(.dragCancel(5)) && la().count == 3, "after the drop it is an ordinary return")

    let (b, lb) = rig(); _ = b.move(30, 0, at: edge, type: .leftMouseDragged); b.sent = []
    _ = b.move(-30, 0, type: .leftMouseDragged)
    check(lb() == ["out", "end"], "mac drag is cleaned up on return \(lb())")
    check(!b.s.remote && b.sent.suffix(2) == [.dragCancel(5), .leave], "coming back before the drop cancels \(b.sent)")
    let (c, lc) = rig(false); _ = c.move(30, 0, at: edge, type: .leftMouseDragged)
    check(!c.s.remote && lc().isEmpty && c.sent.isEmpty, "dragging a window does not cross")
    let (k, _) = rig(); k.s.dragged = { [unowned k] in k.buttons = false; return offer }       // 파일을 알아보는 사이에 손을 뗌
    _ = k.move(30, 0, at: edge, type: .leftMouseDragged); check(!k.s.remote && k.sent.isEmpty, "let go while looking: stays \(k.sent)")
    let (d, _) = rig(); _ = d.move(30, 0, at: edge, type: .rightMouseDragged); check(!d.s.remote, "right button does not carry")
    let (e, _) = rig(); e.s.setConnected(true); e.s.setScreen(width: 1080, height: 1920); _ = e.move(30, 0, at: edge, type: .leftMouseDragged)
    check(!e.s.remote, "old windows app cannot take files")
    let (f, lf) = rig(); _ = f.move(30, 0, at: edge, type: .leftMouseDragged); f.sent = []; f.s.setConnected(false)
    check(!f.s.remote && !f.cursor.held && lf() == ["out", "end"], "cut off while carrying returns \(lf())")

    // 윈도우 → 맥
    func over(_ files: Bool = true) -> (Rig, () -> [String]) {
        let (r, l) = rig(); r.buttons = false; _ = r.hotkey(); _ = r.move(-340, 0); _ = r.click(.leftMouseDown); r.sent = []; return (r, l)
    }
    let (g, lg) = over()
    check(g.s.remote, "on windows \(g.s.remote)")
    _ = g.move(-190, 0, type: .leftMouseDragged); check(!g.sent.contains(.dragProbe), "no probe inside")
    _ = g.move(-20, 0, type: .leftMouseDragged); _ = g.move(-3, 0, type: .leftMouseDragged)
    check(g.sent.filter { $0 == .dragProbe }.count == 1, "asks windows once at its edge \(g.sent)")
    _ = g.move(-30, 0, type: .leftMouseDragged); check(g.s.remote, "no answer yet: stays")
    g.s.receive(.dragOffer(id: 8, items: [DragItem(name: "b", dir: true)]))
    check(!g.s.remote && lg() == ["in 8 1 true"] && g.sent.last == .leave && g.cursor.releasedAt != nil, "answer after a full push brings it over \(lg())")
    check(!g.sent.contains(.dragCancel(8)), "taking it is not a cancel")
    let (h, lh) = over()
    _ = h.move(-210, 0, type: .leftMouseDragged); h.s.receive(.dragOffer(id: 9, items: [])); check(h.s.remote, "not pushed enough yet")
    _ = h.move(50, 0, type: .leftMouseDragged)
    check(h.sent.contains(.dragCancel(9)), "moving back inside frees the edge on windows \(h.sent)")
    _ = h.move(-90, 0, type: .leftMouseDragged)
    check(h.s.remote && h.sent.filter { $0 == .dragProbe }.count == 2 && lh().isEmpty, "moved away and back asks again")
    h.s.receive(.dragOffer(id: 10, items: [])); check(!h.s.remote && lh() == ["in 10 0 true"], "second try works \(lh())")
    let (i, li) = over(); _ = i.move(-240, 0, type: .leftMouseDragged); _ = i.click(.leftMouseUp); i.s.receive(.dragOffer(id: 11, items: []))
    check(i.s.remote && li().isEmpty, "late answer after letting go is ignored")
    let (j, lj) = over(); _ = j.move(-210, 0, type: .leftMouseDragged); j.s.receive(.dragOffer(id: 12, items: [])); _ = j.hotkey()
    check(!j.s.remote && lj().isEmpty, "hotkey does not bring files")
}

private func keyMapTests() {
    let want: [(UInt16, UInt16?)] = [(0, 0x04), (6, 0x1D), (18, 0x1E), (29, 0x27), (36, 0x28), (49, 0x2C), (51, 0x2A), (48, 0x2B), (53, 0x29),
        (55, 0xE0), (54, 0xE4), (59, 0xE3), (62, 0xE7), (58, 0xE2), (61, 0xE6), (56, 0xE1), (60, 0xE5), (79, 0x90),
        (124, 0x4F), (123, 0x50), (125, 0x51), (126, 0x52), (122, 0x3A), (111, 0x45), (117, 0x4C), (76, 0x58), (57, 0x39), (999, nil)]
    for (kc, u) in want { check(KeyMap.usage(forKeyCode: kc) == u, "keycode \(kc)") }
    check(KeyMap.isToggleHotkey(keyCode: 13, flags: [.maskControl, .maskAlternate]), "hotkey")
    check(!KeyMap.isToggleHotkey(keyCode: 13, flags: [.maskControl, .maskAlternate, .maskShift]), "hotkey + shift is not")
    check(!KeyMap.isToggleHotkey(keyCode: 13, flags: [.maskControl]), "ctrl+w is not")
    check(KeyMap.isToggleHotkey(keyCode: 13, flags: [.maskControl, .maskAlternate, .maskAlphaShift]), "caps lock does not matter")
}

private func edgeTests() {
    func c(_ x: Double, _ y: Double, _ dx: Double, _ dy: Double, _ s: [CGRect], _ e: Edge) -> Double? {
        EdgeGeometry.crossing(at: CGPoint(x: x, y: y), delta: CGVector(dx: dx, dy: dy), screens: s, edge: e)
    }
    func is_(_ v: Double?, _ w: Double) -> Bool { v.map { abs($0 - w) < 0.01 } ?? false }
    check(is_(c(1511, 491, 5, 0, one, .right), 0.5), "right edge middle")
    check(c(1511, 491, -5, 0, one, .right) == nil, "moving inward")
    check(c(1511, 3, 5, 0, one, .right) == nil && c(1511, 979, 5, 0, one, .right) == nil, "corners excluded")
    check(c(1500, 491, 5, 0, one, .right) == nil, "not at the edge")
    check(c(1511, 491, 5, 0, one, .off) == nil && c(1511, 491, 5, 0, one, .left) == nil, "off / other edge")
    check(is_(c(0, 491, -5, 0, one, .left), 0.5) && is_(c(756, 0, 0, -5, one, .top), 0.5) && is_(c(756, 981, 0, 5, one, .bottom), 0.5), "other edges")
    let side = one + [CGRect(x: 1512, y: 0, width: 1920, height: 1080)]
    check(c(1511, 491, 5, 0, side, .right) == nil && is_(c(3431, 540, 5, 0, side, .right), 0.5), "two side by side")
    let part = one + [CGRect(x: 1512, y: 0, width: 800, height: 500)]
    check(c(1511, 300, 5, 0, part, .right) == nil && c(1511, 700, 5, 0, part, .right) != nil, "partly covered edge")
    let stack = one + [CGRect(x: 0, y: -1080, width: 1512, height: 1080)]
    check(c(756, 0, 0, -5, stack, .top) == nil && is_(c(756, -1080, 0, -5, stack, .top), 0.5), "stacked screens")
    check(c(9999, 9999, 5, 0, one, .right) == nil, "outside every screen")
    check(EdgeGeometry.point(on: one[0], edge: .right, fraction: 0.5) == CGPoint(x: 1509, y: 491), "return point")

    // 옆으로 밀어 놓은 윈도우: 같은 높이로 넘어가고 같은 높이로 돌아온다
    let win = CGSize(width: 1920, height: 1080)
    func level(_ x: Double, _ y: Double, _ s: [CGRect], _ e: Edge, _ shift: Double) -> Double { EdgeGeometry.level(CGPoint(x: x, y: y), screens: s, edge: e, shift: shift, guest: win) }
    // 맥 0...982, 가운데 491. 200 내려 놓으면 윈도우는 151...1231
    check(abs(level(1511, 691, one, .right, 200) - 0.5) < 0.001 && abs(level(0, 691, one, .left, 200) - 0.5) < 0.001, "level follows the shift")
    check(level(1511, 20, one, .right, 200) == 0, "above the windows screen enters at its top")
    check(abs(level(756 + 300, 0, one, .top, 300) - 0.5) < 0.001 && abs(level(756 - 300, 981, one, .bottom, -300) - 0.5) < 0.001, "level along top and bottom")
    for (e, s) in [(Edge.right, 200.0), (.left, -150), (.top, 400), (.bottom, -400)] { for f in [0.4, 0.5, 0.6] {
        let p = EdgeGeometry.back(f, screens: one, edge: e, shift: s, guest: win)!
        check(abs(level(p.x, p.y, one, e, s) - f) < 0.002, "there and back \(e) \(f)")
    } }
    check(EdgeGeometry.back(1, screens: one, edge: .right, shift: 200, guest: win) == CGPoint(x: 1509, y: 981), "below the mac comes back at its bottom")
    check(EdgeGeometry.back(0.5, screens: one, edge: .off, shift: 200, guest: win) == nil && EdgeGeometry.back(0.5, screens: [], edge: .right, shift: 1, guest: win) == nil, "nowhere to go back")
    let two = [CGRect(x: 0, y: 0, width: 2752, height: 1152), CGRect(x: 561, y: 1152, width: 1680, height: 1092)]
    check(EdgeGeometry.back(0.9, screens: two, edge: .right, shift: 600, guest: win).map { $0.x == 2238 && $0.y > 1152 } ?? false, "comes back to the screen at that height")
    check(EdgeGeometry.back(0.5, screens: side, edge: .right, shift: 10, guest: win).map { $0.x == 3429 } ?? false, "side by side: outer screen wins")
}

private func stateTests() {
    var s = SwitchState()
    s.screen = (1080, 1920); s.edge = .right
    if case .enter(let x, let y)? = s.enter(at: 0.5).first { check(x == 0 && near(y, 32767, 20), "enter from right edge") } else { check(false, "enter msg") }
    var r = s.move(dx: 540, dy: 0)
    if case .mouseMove(let x, _)? = r.msgs.first { check(near(x, 32767, 40), "move half") } else { check(false, "move msg") }
    _ = s.move(dx: 9999, dy: 9999); r = s.move(dx: 10, dy: 10)
    check(r.msgs == [.mouseMove(x: 65535, y: 65535)] && !r.returnToMac, "clamped at far corner")
    r = s.move(dx: -1070, dy: 0); check(!r.returnToMac, "inside")
    r = s.move(dx: -30, dy: 0); check(!r.returnToMac, "light touch stays")
    r = s.move(dx: -10, dy: 0); check(r.returnToMac, "pushing returns")
    _ = s.key(usage: 4, down: true)
    check(s.leave() == [.leave] && s.key(usage: 4, down: false).isEmpty, "leave clears pressed keys")
    if case .enter(let x, let y)? = s.enter(at: nil).first { check(x == 0 && y == 65535, "hotkey keeps last place") }
    // 가로형 모니터: 네 방향 모두 같은 비율 자리로 들어가고, 안쪽으로 가면 남고, 바깥으로 밀면 돌아온다
    for (w, h) in [(1920, 1080), (2560, 1440), (3840, 2160), (3440, 1440), (3840, 1080)] as [(Int32, Int32)] {
        for (e, out) in [(Edge.right, (-40.0, 0.0)), (.left, (40, 0)), (.top, (0, 40)), (.bottom, (0, -40))] {
            var g = SwitchState(); g.screen = (w, h); g.edge = e
            _ = g.enter(at: 0.25)
            let inside = g.move(dx: -out.0 * 5, dy: -out.1 * 5)
            check(!inside.returnToMac && abs(g.fraction - 0.25) < 0.001, "wide \(w)x\(h) \(e): enters and stays")
            _ = g.move(dx: out.0 * 5, dy: out.1 * 5)
            check(g.move(dx: out.0, dy: out.1).returnToMac && abs(g.fraction - 0.25) < 0.001, "wide \(w)x\(h) \(e): returns at same place")
        }
    }

    var t = SwitchState(); t.screen = (1080, 1920); t.edge = .off
    if case .enter(let x, let y)? = t.enter(at: nil).first { check(near(x, 32767, 40) && near(y, 32767, 40), "first hotkey starts at center") }
    r = t.move(dx: -99999, dy: 0); check(!r.returnToMac, "edge off never returns")
    var l = SwitchState(); l.screen = (1080, 1920); l.edge = .left
    if case .enter(let x, _)? = l.enter(at: 0.2).first { check(x == 65535, "left edge enters at right side") }
    r = l.move(dx: 100, dy: 0); check(r.returnToMac, "left edge returns to the right")
}

private func switcherTests() {
    // 단축키로 갔다가 돌아오기
    let a = Rig()
    check(a.mod(59, raw: 0x40001) && a.mod(58, raw: 0xC0021), "local modifiers reach mac")
    check(!a.hotkey(), "hotkey is swallowed")
    check(a.s.remote && a.cursor.held && a.remote == [true], "hotkey enters")
    check(a.mod(58, raw: 0x40001) && a.mod(59, raw: 0), "ups of keys pressed on mac go back to mac")
    check(a.sent.count == 1, "nothing leaks to windows: \(a.sent)")
    a.sent = []
    check(!a.key(0, true) && !a.key(0, true, rep: true) && !a.key(0, false), "remote keys swallowed")
    check(a.sent == [.key(usage: 4, down: true), .key(usage: 4, down: true), .key(usage: 4, down: false)], "keys forwarded: \(a.sent)")
    a.sent = []
    check(!a.mod(55, raw: 0x100008) && !a.key(8, true, .maskCommand) && !a.key(8, false, .maskCommand) && !a.mod(55, raw: 0), "cmd+c swallowed")
    check(a.sent == [.key(usage: 0xE0, down: true), .key(usage: 6, down: true), .key(usage: 6, down: false), .key(usage: 0xE0, down: false)], "cmd+c is ctrl+c: \(a.sent)")
    a.sent = []
    check(!a.key(79, true) && !a.key(79, false) && a.sent == [.key(usage: 0x90, down: true), .key(usage: 0x90, down: false)], "f18 is hangul")
    a.sent = []
    check(!a.click(.leftMouseDown) && !a.click(.leftMouseUp) && !a.click(.otherMouseDown, 3) && !a.click(.otherMouseUp, 3) && !a.click(.rightMouseDown, 1) && !a.click(.rightMouseUp, 1), "clicks swallowed")
    check(a.sent == [.button(1, down: true), .button(1, down: false), .button(4, down: true), .button(4, down: false), .button(2, down: true), .button(2, down: false)], "buttons: \(a.sent)")
    a.sent = []
    let w = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 50, wheel2: 25, wheel3: 0)!
    check(!a.s.handle(.scrollWheel, w) && a.sent == [.wheel(dy: 120, dx: -60)], "wheel: \(a.sent)")
    a.sent = []
    for _ in 0..<5 { _ = a.s.handle(.scrollWheel, CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -1, wheel2: 0, wheel3: 0)!) }
    check(a.sent.reduce(0) { if case .wheel(let dy, _) = $1 { return $0 + Int(dy) }; return $0 } == -12, "small wheel steps add up: \(a.sent)")
    a.sent = []
    check(!a.hotkey() && !a.s.remote && a.sent == [.leave] && !a.cursor.held && a.cursor.releasedAt == nil, "hotkey returns, pointer stays")
    check(a.key(0, true) && a.key(0, false) && a.move(1, 1), "back to normal")

    // 화면 끝
    let b = Rig(), edge = CGPoint(x: 1511, y: 491)
    check(b.move(10, 0, at: edge) && !b.s.remote, "light touch does not cross")
    check(b.move(-3, 0) && b.move(10, 0, at: edge) && !b.s.remote, "moving away resets the push")
    _ = b.move(20, 0, at: edge)
    check(b.s.remote, "push crosses")
    b.sent = []
    _ = b.move(0, 480); _ = b.move(-40, 0)
    check(!b.s.remote && b.sent.last == .leave, "edge returns")
    check(b.cursor.releasedAt.map { $0.x == 1509 && abs($0.y - 736) < 4 } ?? false, "pointer comes back at matching height: \(String(describing: b.cursor.releasedAt))")
    let d = Rig(); d.buttons = true
    _ = d.move(99, 0, at: edge); _ = d.move(99, 0, at: edge, type: .leftMouseDragged)
    check(!d.s.remote, "no crossing while dragging")

    // 옆으로 밀어 놓기 + 배율 150%인 4K
    let k = Rig(); k.s.setScreen(width: 3840, height: 2160); k.s.setScale(150); k.s.place = Place(edge: .right, shift: 200)
    // 맥에서 본 크기 2560×1440 → 세로 -29...1411
    _ = k.move(30, 0, at: CGPoint(x: 1511, y: 691))
    if case .enter(let x, let y)? = k.sent.last { check(x == 0 && near(y, 32767, 60), "shifted: enters at the same height \(y)") } else { check(false, "shifted enter") }
    _ = k.move(0, 72)
    if case .mouseMove(_, let y)? = k.sent.last { check(near(y, 36044, 60), "150%: moves as far as on mac \(y)") } else { check(false, "scaled move") }
    _ = k.move(-20, 0); check(k.s.remote, "150%: light touch stays")
    _ = k.move(-6, 0)
    check(!k.s.remote && k.cursor.releasedAt.map { $0.x == 1509 && abs($0.y - 763) < 2 } ?? false, "shifted: returns at the same height \(String(describing: k.cursor.releasedAt))")

    // 막히는 경우
    let n = Rig(); n.s.setConnected(false)
    check(!n.hotkey() && !n.s.remote && n.blocked == [.notConnected], "not connected")
    _ = n.move(99, 0, at: edge); check(!n.s.remote && n.blocked == [.notConnected], "edge is just a wall when offline")
    let p = Rig(); p.secure = true
    _ = p.hotkey(); check(!p.s.remote && p.blocked == [.secureInput], "secure input blocks")
    let q = Rig(); _ = q.hotkey(); q.sent = []; q.secure = true; q.s.poll()
    check(!q.s.remote && q.sent == [.leave] && q.blocked == [.secureInput], "secure input while remote returns")
    let z = Rig(); _ = z.hotkey(); z.s.setConnected(false)
    check(!z.s.remote && !z.cursor.held && z.remote == [true, false], "disconnect returns at once")
    let y = Rig(); _ = y.hotkey(); y.s.setConnected(true)
    check(!y.s.remote && !y.cursor.held, "a replaced connection returns to mac")
    _ = y.hotkey(); check(!y.s.remote, "waits for the new screen size")
    y.s.setScreen(width: 1080, height: 1920); _ = y.hotkey(); check(y.s.remote, "works again after that")
    let h = Rig(); _ = h.hotkey(); _ = h.key(0, true); _ = h.hotkey()
    check(h.key(0, false), "up after return goes to mac")
}

/// 맥 판단 로직 → 암호 연결 → 윈도우 입력 재현 순서까지 한 번에 본다.
func switchLinkTests() {
    Log.start(dir: tempDir())
    let m = MacSide(port: 48105), data = tempDir()
    let p = paired(m, data)
    let cur = FakeCursor()
    let s = Switcher(send: { m.link.send($0) }, cursor: cur)
    s.secureInput = { false }; s.buttonsDown = { false }; s.screens = { one }
    check(waitFor(3) { m.msgs.contains(.screenInfo(width: 1080, height: 1920)) } != nil, "windows tells its size")
    s.setConnected(true); s.setScreen(width: 1080, height: 1920)
    s.toggle()
    for down in [true, false] { _ = s.handle(down ? .keyDown : .keyUp, CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: down)!) }
    for i in 0..<3000 {
        let e = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: .zero, mouseButton: .left)!
        e.setIntegerValueField(.mouseEventDeltaX, value: i % 2 == 0 ? 3 : -3)
        _ = s.handle(.mouseMoved, e)
    }
    _ = s.handle(.keyDown, CGEvent(keyboardEventSource: nil, virtualKey: 11, keyDown: true)!)
    s.toggle()
    check(waitFor(5) { p.has("SINK key 0x05 up") } != nil, "released on leave: \(p.out.suffix(200))")
    check(p.has("SINK key 0x04 down\nSINK key 0x04 up"), "order kept")
    // 끊기면 윈도우도 스스로 뗀다
    s.toggle(); _ = s.handle(.keyDown, CGEvent(keyboardEventSource: nil, virtualKey: 6, keyDown: true)!)
    check(waitFor(3) { p.has("SINK key 0x1d down") } != nil, "held key arrives")
    m.link.stop()
    check(waitFor(5) { p.has("SINK key 0x1d up") } != nil, "released on disconnect")
    p.end()
}
