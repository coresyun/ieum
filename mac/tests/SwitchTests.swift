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
    carryTests(); keyMapTests(); edgeTests(); sidesTests(); stateTests(); switcherTests()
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

    // 윈도우에서 끌고 온 파일을 놓지 않고 윈도우로 되돌아가기: 끌기는 내려놓고 포인터만 넘어간다
    let (tb, ltb) = rig(false); tb.s.letGo = { true }
    _ = tb.move(30, 0, at: edge, type: .leftMouseDragged)
    check(tb.s.remote && ltb() == ["out"] && !tb.sent.contains(where: { if case .dragOffer = $0 { true } else { false } }) && !tb.sent.contains(.button(1, down: true)),
          "goes back without the file and without a pressed button \(tb.sent) \(ltb())")
    tb.buttons = false; tb.sent = []
    check(tb.click(.leftMouseUp) && tb.sent.isEmpty && ltb() == ["out", "end"], "letting go there is not sent and tidies the mac \(tb.sent) \(ltb())")
    let (tc, ltc) = rig(false); tc.s.letGo = { true }; _ = tc.move(30, 0, at: edge, type: .leftMouseDragged); _ = tc.move(-400, 0, type: .leftMouseDragged)
    check(!tc.s.remote && ltc() == ["out", "end"], "coming straight back tidies too \(ltc())")
    let (sw, _) = rig(false); var seen = 0; sw.s.swallow = { _, _ in seen += 1; return true }
    check(!sw.move(30, 0, at: edge) && !sw.s.remote && seen == 1, "a swallowed signal is dropped and does not cross")
    let (sx, _) = rig(false); sx.buttons = false; var asked = 0; sx.s.swallow = { _, _ in asked += 1; return false }
    _ = sx.move(30, 0, at: edge); _ = sx.move(30, 0); let was = asked; _ = sx.move(5, 0)
    check(sx.s.remote && asked == was, "nothing is swallowed while on windows")
    let (td, _) = rig(false); td.s.letGo = { false }; _ = td.move(30, 0, at: edge, type: .leftMouseDragged); check(!td.s.remote, "dragging a window still does not cross")

    // 높이 맞추기: 두 곳에서 짚은 자리로 윈도우 상자의 위치와 크기를 계산한다
    let ws = CGRect(x: 0, y: 0, width: 2752, height: 1152), wg = CGSize(width: 1080, height: 1920)
    let sp = Layout.fit(.right, screen: ws, marks: [(288, (288.0 - 160) / 2092.8), (864, (864.0 - 160) / 2092.8)], guest: wg)
    check(sp.map { $0.x == 2752 && abs($0.y - 160) < 0.01 && abs($0.zoom - 1.09) < 0.0001 } ?? false, "two marks give back the place they came from \(String(describing: sp))")
    let spl = Layout.fit(.left, screen: ws, marks: [(288, 0.25), (864, 0.75)], guest: wg)
    check(spl.map { abs($0.zoom - 0.6) < 0.0001 && abs($0.x + 648) < 0.01 && abs($0.y) < 0.01 } ?? false, "on the left the box sits against the left edge \(String(describing: spl))")
    let spb = Layout.fit(.bottom, screen: ws, marks: [(688, 0.25), (2064, 0.75)], guest: CGSize(width: 1920, height: 1080))
    check(spb.map { abs($0.zoom - 2752.0 / 1920) < 0.0001 && abs($0.x) < 0.01 && $0.y == 1152 } ?? false, "below, it is fitted along the width \(String(describing: spb))")
    check(Layout.fit(.right, screen: ws, marks: [(288, 0.5), (864, 0.52)], guest: wg) == nil && Layout.fit(.right, screen: ws, marks: [(288, 0.7), (864, 0.2)], guest: wg) == nil
          && Layout.fit(.right, screen: ws, marks: [(288, 0.1), (864, 0.9)], guest: CGSize(width: 100, height: 100)) == nil, "marks too close, upside down or far too large are refused")
    // 맞추는 동안: 클릭은 윈도우에 가지 않고 자리만 알려 주며, 끝으로 밀어도 돌아오지 않는다
    let (mk, _) = rig(false); mk.buttons = false
    var marks: [Double?] = []
    mk.s.mark(.right, at: 0.25) { marks.append($0) }
    check(mk.s.remote, "marking goes over to windows")
    mk.sent = []
    check(!mk.click(.leftMouseDown) && !mk.click(.leftMouseUp) && !mk.sent.contains(where: { if case .button = $0 { true } else { false } }), "the click is not sent \(mk.sent)")
    check(marks.count == 1 && abs((marks[0] ?? -1) - 0.25) < 0.01, "it reports where the pointer is \(marks)")
    for _ in 0..<20 { _ = mk.move(-200, 0) }
    check(mk.s.remote, "pushing back out does nothing while marking")
    _ = mk.move(0, 300); _ = mk.click(.leftMouseDown)
    check(marks.count == 2 && (marks[1] ?? 0) > 0.3, "the second mark is lower \(marks)")
    mk.s.endMark(at: nil)
    check(!mk.s.remote && marks.count == 2, "ending does not report again")
    mk.s.mark(.right, at: 0.5) { marks.append($0) }; mk.s.setConnected(false)
    check(marks.count == 3 && marks[2] == nil, "losing the link gives up \(marks)")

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
    check(EdgeGeometry.point(on: one[0], edge: .right, fraction: 0.5) == CGPoint(x: 1509, y: 491), "return point")
    let win = CGSize(width: 1080, height: 1920)
    let two = [CGRect(x: 0, y: 0, width: 2752, height: 1152), CGRect(x: 561, y: 1152, width: 1680, height: 1092)]
    func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.01 }
    func same(_ a: CGRect, _ x: Double, _ y: Double, _ w: Double, _ h: Double) -> Bool { near(a.minX, x) && near(a.minY, y) && near(a.width, w) && near(a.height, h) }
    func frame(_ e: Edge, _ s: [CGRect], _ spot: Spot? = nil) -> CGRect { Layout.frame(Place(edge: e, spot: spot), screens: s, guest: win) }

    // 손대지 않았을 때: 그쪽 맨 바깥 모니터에 높이(또는 폭)를 맞춰 붙는다
    check(same(frame(.right, one), 1512, 0, 982 * 1080 / 1920, 982) && same(frame(.left, one), -982 * 1080 / 1920, 0, 982 * 1080 / 1920, 982), "preset right and left fit the height")
    check(same(frame(.top, one), 0, -1512 * 1920 / 1080, 1512, 1512 * 1920 / 1080) && same(frame(.bottom, one), 0, 982, 1512, 1512 * 1920 / 1080), "preset top and bottom fit the width")
    check(same(frame(.right, two), 2752, 0, 648, 1152), "wide monitor: its whole right edge meets windows \(frame(.right, two))")
    check(same(frame(.bottom, two), 561, 2244, 1680, 1680 * 1920 / 1080), "preset bottom goes under the lower screen")
    check(same(frame(.off, two), 2752, 0, 648, 1152), "off is drawn on the right")
    let stack = [CGRect(x: 0, y: 0, width: 1000, height: 500), CGRect(x: 0, y: 500, width: 1000, height: 500)]
    check(same(frame(.right, stack), 1000, 0, 562.5, 1000), "two screens ending at the same line share windows")
    check(frame(.right, []).size == win, "no screen")

    // 윈도우와 맞닿지 않은 모니터에서 넘어가기: 위에 얹힌 좁은 모니터의 오른쪽 끝에서도 오른쪽 윈도우로 간다
    let wide = CGRect(x: 0, y: 0, width: 2752, height: 1152), top = CGRect(x: 561, y: -1092, width: 1680, height: 1092), both = [wide, top]
    let gw = CGRect(x: 2752, y: 0, width: 900, height: 1600)
    func far(_ x: Double, _ y: Double, _ dx: Double, _ dy: Double, _ s: [CGRect] = both, _ g: CGRect = gw) -> (side: Edge, f: Double)? {
        Layout.crossFar(at: CGPoint(x: x, y: y), delta: CGVector(dx: dx, dy: dy), screens: s, guest: g)
    }
    func fh(_ v: (side: Edge, f: Double)?, _ e: Edge, _ f: Double) -> Bool { v.map { $0.side == e && abs($0.f - f) < 0.002 } ?? false }
    check(Layout.cross(at: CGPoint(x: 2240.5, y: -546), delta: CGVector(dx: 5, dy: 0), screens: both, guest: gw) == nil, "the upper screen does not touch windows")
    check(fh(far(2240.5, -546, 5, 0), .right, 8.0 / 1600) && fh(far(2240.5, -20, 5, 0), .right, 8.0 / 1600), "but its right edge still crosses, into the nearest end of windows")
    let under = [wide, CGRect(x: 561, y: 1152, width: 1680, height: 1092)]
    check(fh(far(2240.5, 1500, 5, 0, under), .right, 1500.0 / 1600) && fh(far(2240.5, 2000, 5, 0, under), .right, 1592.0 / 1600), "a screen beside windows goes in at the same height, a underer one at the bottom")
    check(far(2240.5, -546, -5, 0) == nil && far(2000, -546, 5, 0) == nil && far(2240.5, -1090, 5, 0) == nil, "only pushing outward at the edge, not at corners")
    check(far(561.5, -546, -5, 0) == nil && far(1400, -1091.5, 0, -5) == nil, "not toward sides where windows is not")
    check(far(2751.5, 500, 5, 0) == nil, "the touching screen uses the usual rule")
    check(far(2240.5, -546, 5, 0, both + [CGRect(x: 2300, y: -800, width: 400, height: 600)]) == nil, "a screen in the way stops it")
    check(Layout.back(.right, 8.0 / 1600, screens: both, guest: gw).map { $0.x == 2749 && abs($0.y - 8) < 1 } ?? false, "coming back lands on the screen that touches windows")
    // 돌아올 때: 윈도우에서 나온 높이에 있는 모니터로 온다(맞닿은 모니터가 그 높이에 없으면 떨어진 모니터로)
    let tall = CGRect(x: 2752, y: 250, width: 1210, height: 2150)
    let pw = Layout.back(.right, (700.0 - 250) / 2150, screens: under, guest: tall), pm = Layout.back(.right, (1800.0 - 250) / 2150, screens: under, guest: tall)
    check(pw.map { $0.x == 2749 && abs($0.y - 700) < 1 } ?? false, "at the wide screen's height it comes back to the wide screen \(String(describing: pw))")
    check(pm.map { $0.x == 2238 && abs($0.y - 1800) < 1 } ?? false, "below it, it comes back to the lower screen at the same height \(String(describing: pm))")
    let pl = Layout.back(.right, (2350.0 - 250) / 2150, screens: under, guest: tall)
    check(pl.map { $0.x == 2749 && $0.y > 1140 } ?? false, "below every screen it comes back to the nearest end of the touching one \(String(describing: pl))")
    check(Layout.back(.right, (1800.0 - 250) / 2150, screens: under + [CGRect(x: 2300, y: 1500, width: 400, height: 600)], guest: tall).map { $0.x == 2697 } ?? false, "a screen in the way is the one it comes back to")
    for y in [1300.0, 1800, 2200] { let q = CGPoint(x: 2240.5, y: y)
        let c = Layout.crossFar(at: q, delta: CGVector(dx: 5, dy: 0), screens: under, guest: tall), b = c.flatMap { Layout.back($0.side, $0.f, screens: under, guest: tall) }
        check(b.map { abs($0.y - y) < 1 && $0.x == 2238 } ?? false, "from the lower screen and back is the same height \(y) \(String(describing: b))") }

    // 넘어가기: 맞닿은 곳에서만, 그 자리의 높이대로
    func c(_ x: Double, _ y: Double, _ dx: Double, _ dy: Double, _ s: [CGRect], _ g: CGRect) -> (side: Edge, f: Double)? {
        Layout.cross(at: CGPoint(x: x, y: y), delta: CGVector(dx: dx, dy: dy), screens: s, guest: g)
    }
    func hit(_ v: (side: Edge, f: Double)?, _ e: Edge, _ f: Double) -> Bool { v.map { $0.side == e && abs($0.f - f) < 0.002 } ?? false }
    let r1 = frame(.right, one)
    check(hit(c(1511, 491, 5, 0, one, r1), .right, 0.5), "right edge middle")
    check(c(1511, 491, -5, 0, one, r1) == nil && c(1500, 491, 5, 0, one, r1) == nil, "moving inward, not at the edge")
    check(c(1511, 3, 5, 0, one, r1) == nil && c(1511, 979, 5, 0, one, r1) == nil, "corners excluded")
    check(c(0, 491, -5, 0, one, r1) == nil && c(756, 0, 0, -5, one, r1) == nil, "other edges are walls")
    check(hit(c(0, 491, -5, 0, one, frame(.left, one)), .left, 0.5) && hit(c(756, 0, 0, -5, one, frame(.top, one)), .top, 0.5) && hit(c(756, 981, 0, 5, one, frame(.bottom, one)), .bottom, 0.5), "other sides")
    check(c(9999, 9999, 5, 0, one, r1) == nil, "outside every screen")
    let w2 = frame(.right, two)
    check(hit(c(2751, 576, 5, 0, two, w2), .right, 0.5) && hit(c(2751, 100, 5, 0, two, w2), .right, 100.0 / 1152) && hit(c(2751, 1100, 5, 0, two, w2), .right, 1100.0 / 1152), "wide monitor: top to bottom maps to windows top to bottom")
    check(c(2240, 1700, 5, 0, two, w2) == nil, "the other screen's edge is a wall")
    // 아래 모니터 오른쪽에 붙인 윈도우: 위 모니터의 튀어나온 아랫변과도 맞닿는다
    let low = frame(.right, two, Spot(x: 2241, y: 1152, zoom: 1092.0 / 1920))
    check(same(low, 2241, 1152, 614.25, 1092), "placed by hand \(low)")
    check(hit(c(2240, 1698, 5, 0, two, low), .right, 0.5) && c(2751, 576, 5, 0, two, low) == nil, "crosses from the screen it touches")
    check(hit(c(2500, 1151, 0, 5, two, low), .bottom, 259 / 614.25) && c(2800, 1151, 0, 5, two, low) == nil, "crosses down from the overhang")
    check(Layout.sides(low, two) == [.right, .bottom] && Layout.sides(w2, two) == [.right], "sides that touch")
    // 일부만 맞닿게 내려 놓음: 맞닿은 높이에서만 넘어간다
    let part = frame(.right, one, Spot(x: 1512, y: 600, zoom: 0.5))
    check(same(part, 1512, 600, 540, 960) && c(1511, 300, 5, 0, one, part) == nil && hit(c(1511, 840, 5, 0, one, part), .right, 0.25), "partly touching")

    // 돌아오기: 같은 자리로. 맞닿지 않은 높이면 가장 가까운 끝으로
    for (g, s, e) in [(r1, one, Edge.right), (frame(.left, one), one, .left), (frame(.top, one), one, .top), (frame(.bottom, one), one, .bottom), (w2, two, .right), (low, two, .right), (low, two, .bottom)] { for f in [0.2, 0.5, 0.8] {
        guard let p = Layout.back(e, f, screens: s, guest: g) else { check(false, "back \(e) \(f)"); continue }
        let d: CGVector = e == .right ? CGVector(dx: 5, dy: 0) : e == .left ? CGVector(dx: -5, dy: 0) : e == .top ? CGVector(dx: 0, dy: -5) : CGVector(dx: 0, dy: 5)
        let q = CGPoint(x: e == .right ? p.x + 2 : e == .left ? p.x - 3 : p.x, y: e == .bottom ? p.y + 2 : e == .top ? p.y - 3 : p.y)
        check(hit(Layout.cross(at: q, delta: d, screens: s, guest: g), e, f), "there and back \(e) \(f) \(p)")
    } }
    check(Layout.back(.right, 1, screens: one, guest: part).map { $0.x == 1509 && $0.y == 981 } ?? false, "below the mac comes back at its bottom")
    check(Layout.back(.left, 0.5, screens: one, guest: r1) == nil && Layout.back(.right, 0.5, screens: [], guest: r1) == nil, "nowhere to go back")

    // 끌어다 놓기: 어디에 놓아도 모니터와 겹치지 않고 어느 한 모니터에 붙는다
    func ok(_ g: CGRect, _ s: [CGRect]) -> Bool { !s.contains { $0.intersection(g).width > 0.01 && $0.intersection(g).height > 0.01 } && !Layout.sides(g, s).isEmpty }
    var bad = 0
    for x in stride(from: -1500.0, through: 4000, by: 250) { for y in stride(from: -2500.0, through: 3000, by: 250) { for (w, h) in [(648.0, 1152.0), (1920, 1080), (300, 200)] {
        let g = Layout.settle(CGRect(x: x, y: y, width: w, height: h), screens: two)
        if !ok(g, two) || g.width != w || g.height != h { bad += 1 }
    } } }
    check(bad == 0, "settled boxes touch a screen and overlap none (\(bad) bad)")
    check(same(Layout.settle(CGRect(x: 2760, y: 300, width: 648, height: 1152), screens: two), 2752, 300, 648, 1152), "pulled to the nearest edge, keeps its height")
    check(same(Layout.settle(CGRect(x: 2760, y: 12, width: 648, height: 1152), screens: two, snap: 20), 2752, 0, 648, 1152), "snaps flush with the screen")
    check(same(Layout.settle(CGRect(x: 2760, y: 12, width: 648, height: 1152), screens: two), 2752, 12, 648, 1152), "no snapping for fine steps")
    check(same(Layout.settle(CGRect(x: 2760, y: 240, width: 648, height: 700), screens: two, snap: 20), 2752, 226, 648, 700), "snaps to the middle")
    check(same(Layout.settle(CGRect(x: 2241, y: 900, width: 614.25, height: 1092), screens: two), 2241, 1152, 614.25, 1092), "cannot slide into another screen")
    check(same(Layout.settle(CGRect(x: 1600, y: 900, width: 540, height: 960), screens: one), 1512, 742, 540, 960), "a quarter stays touching")

    // 크기 바꾸기: 붙은 변은 그대로 두고, 옆 모니터 높이에 가까우면 딱 맞춘다
    check(near(Layout.snapZoom(0.61, frame: w2, guest: win, screens: two, within: 30), 0.6) && near(Layout.snapZoom(0.7, frame: w2, guest: win, screens: two, within: 30), 0.7), "zoom snaps to the screen height")
    check(Layout.snapZoom(9, frame: w2, guest: win, screens: two, within: 0) == 4 && Layout.snapZoom(0.01, frame: w2, guest: win, screens: two, within: 0) == 0.2, "zoom limits")
    check(same(Layout.resized(w2, zoom: 0.8, guest: win, screens: two), 2752, 0, 864, 1536), "grows away from the mac")
    let l2 = frame(.left, two)
    check(same(l2, -648, 0, 648, 1152) && same(Layout.resized(l2, zoom: 0.8, guest: win, screens: two), -864, 0, 864, 1536), "on the left it grows leftwards")
    check(Layout.legacy(w2, screens: two).edge == 2 && Layout.legacy(l2, screens: two).edge == 1 && Layout.legacy(frame(.top, one), screens: one).edge == 3 && Layout.legacy(frame(.bottom, one), screens: one).edge == 4, "side told to older windows")
    check(Layout.legacy(part, screens: one).shift == 589 && Layout.legacy(r1, screens: one).shift == 0, "shift told to older windows")
}

/// 여러 쪽이 맞닿은 윈도우: 들어온 쪽이 아닌 쪽으로도 돌아갈 수 있다.
private func sidesTests() {
    var s = SwitchState(); s.screen = (1001, 1001); s.sides = [.right, .bottom]
    check(s.enter(at: 0.25, side: .bottom) == [.enter(x: 16384, y: 0)], "enters through the top when windows is below")
    _ = s.move(dx: 0, dy: 100); _ = s.move(dx: 0, dy: -130)
    check(s.wantsBack && s.pushSide == .bottom && abs(s.fraction - 0.25) < 0.001, "pushes back up \(s.push)")
    _ = s.move(dx: 0, dy: 500)
    check(!s.wantsBack, "moving in forgets the push")
    _ = s.move(dx: -300, dy: 0)
    check(s.wantsBack && s.pushSide == .right && abs(s.fraction - 0.5) < 0.001, "pushes out the left side \(s.push) \(s.fraction)")
    _ = s.move(dx: 2000, dy: 0); _ = s.move(dx: 100, dy: 0)
    check(!s.wantsBack, "a side that touches nothing is a wall")
    s.sides = []
    _ = s.move(dx: -3000, dy: 0); check(!s.wantsBack, "off: no way back by pushing")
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
    let k = Rig(); k.s.setScreen(width: 3840, height: 2160); k.s.setScale(150); k.s.place = Place(edge: .right, spot: Spot(x: 1512, y: -29, zoom: 1))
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
