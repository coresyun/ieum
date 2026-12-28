import CoreGraphics
import Foundation

/// 맥 포인터를 붙잡고 놓는 일. 실제 구현은 app 쪽에 있다.
protocol CursorControl: AnyObject {
    func hold()
    /// 붙잡은 동안 마우스가 움직일 때마다 부른다. 맥이 포인터를 가져가 더는 붙잡아 둘 수 없으면(미션 컨트롤 등) true.
    func keep(_ p: CGPoint) -> Bool
    /// 놓는다. p가 있으면 그 자리로 옮긴다.
    func release(at p: CGPoint?)
}

enum Blocked { case notConnected, secureInput }

/// 맥에서 가로챈 입력을 맥에 둘지 윈도우로 보낼지 정한다. 한 스레드에서만 부른다.
final class Switcher {
    var place = Place(edge: .right) { didSet { known = nil; push = 0; if place.edge == .off { state.sides = [] } } }
    var secureInput: () -> Bool = { false }
    var buttonsDown: () -> Bool = { false }
    var screens: () -> [CGRect] = { [] }
    var onBlocked: ((Blocked) -> Void)?
    var onRemote: ((Bool) -> Void)?
    /// 맥에서 왼쪽 버튼을 누름(그 뒤에 새로 끌기 시작한 파일인지 가리는 데 쓴다).
    var onPress: (() -> Void)?
    /// 맥에서 파일을 끌고 있으면 그 목록(dragOffer).
    var dragged: () -> Msg? = { nil }
    /// 윈도우에서 끌고 와 아직 놓지 않은 파일을 내려놓는다(끌기를 없던 일로 한다). 그런 파일이 있었으면 true.
    var letGo: () -> Bool = { false }
    /// 파일을 끌고 윈도우로 넘어감 → 맥 쪽 끌기를 취소해야 한다.
    var onCarryOut: (() -> Void)?
    /// 끌고 간 파일을 윈도우에 놓았거나, 놓지 않고 돌아옴.
    var onCarryEnd: (() -> Void)?
    /// 윈도우에서 파일을 끌고 이 자리로 넘어옴 → 맥에서 끌기를 이어 가야 한다.
    var onCarryIn: ((_ id: UInt32, _ items: [DragItem], _ at: CGPoint?) -> Void)?
    /// 상대가 파일을 주고받을 수 있는 앱인지.
    var filesOK = false
    var remote: Bool { state.remote }

    private let send: (Msg) -> Void
    private let cursor: CursorControl
    private var state = SwitchState()
    private var connected = false
    private var push = 0.0
    private var known: (screens: [CGRect], guest: CGSize, frame: CGRect)?      // 마지막으로 계산한 윈도우 자리
    private var pushSide = Edge.right
    private var hotkeyHeld = false
    private var marking: (side: Edge, report: (Double?) -> Void)?      // 높이 맞추기 중
    private var carried: UInt32?                    // 맥에서 끌고 간 파일
    private var tidy = false                        // 끌기를 내려놓고 넘어옴: 손을 떼거나 돌아갈 때 맥 쪽을 정리한다
    private var incoming: (id: UInt32, items: [DragItem])?      // 윈도우에서 끌고 있는 파일
    private var probed = false
    private var wheelY = 0, wheelX = 0              // 아직 못 보낸 휠 조각

    init(send: @escaping (Msg) -> Void, cursor: CursorControl) { self.send = send; self.cursor = cursor }

    func setConnected(_ on: Bool) {
        // 새로 연결된 윈도우는 넘어와 있는 줄 모르므로, 이어질 때도 끊길 때도 맥에서 다시 시작한다
        connected = on; filesOK = false
        state.screen = nil
        leave(at: nil)
    }

    func setScreen(width: Int32, height: Int32) { if width > 1, height > 1 { state.screen = (width, height) } }

    /// 윈도우 상자(맥 좌표). 화면 끝으로 넘기지 않거나 윈도우 크기를 모르면 nil. 돌아올 수 있는 쪽도 함께 맞춰 둔다.
    private func frame(_ all: [CGRect]) -> CGRect? {
        guard place.edge != .off, state.screen != nil, !all.isEmpty else { return nil }
        if let k = known, k.screens == all, k.guest == guest { return k.frame }
        let f = Layout.frame(place, screens: all, guest: guest)
        known = (all, guest, f); state.sides = Layout.sides(f, all)
        return f
    }

    /// 윈도우 배율(%).
    func setScale(_ percent: UInt16) { state.scale = Double(min(max(percent, 50), 500)) / 100 }
    private var guest: CGSize { CGSize(width: Double(state.screen?.w ?? 1) / state.scale, height: Double(state.screen?.h ?? 1) / state.scale) }

    /// 높이 맞추기: 윈도우의 side쪽 변 f 자리로 넘어가 있는다. 왼쪽 버튼을 누르면 윈도우에 보내지 않고 그때의 자리(변을 따라 0~1)를 알려 준다.
    /// 그동안은 끝으로 밀어도 돌아오지 않고 키도 보내지 않는다. Esc나 연결이 끊기는 등으로 그만두면 nil을 알려 준다.
    func mark(_ side: Edge, at f: Double, _ report: @escaping (Double?) -> Void) {
        if let m = marking { marking = nil; m.report(nil) }
        if state.remote { leave(at: nil) }
        enter((side: side, f: f))
        if state.remote { marking = (side, report) } else { report(nil) }
    }
    func endMark(at p: CGPoint?) { marking = nil; leave(at: p) }

    /// 지금 모니터들, 윈도우 상자, 윈도우 크기(맥 좌표). 윈도우가 이어져 있지 않으면 nil.
    func layout() -> (screens: [CGRect], frame: CGRect, guest: CGSize)? {
        let all = screens()
        guard connected, let g = frame(all) else { return nil }
        return (all, g, guest)
    }

    func toggle() { if state.remote { leave(at: nil) } else { enter(nil) } }

    /// 가끔 불러 준다. 비밀번호 칸이 열리면 키가 이 앱에 오지 않으므로 바로 맥으로 돌아온다.
    func poll() {
        guard state.remote, secureInput() else { return }
        leave(at: nil)
        onBlocked?(.secureInput)
    }

    /// true면 맥이 그대로 쓰고, false면 맥에서 없앤다.
    func handle(_ type: CGEventType, _ e: CGEvent) -> Bool {
        switch type {
        case .keyDown, .keyUp: return key(e, down: type == .keyDown)
        case .flagsChanged: return modifier(e)
        case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged: return move(e, dragging: type != .mouseMoved)
        case .leftMouseDown, .rightMouseDown, .otherMouseDown: return button(e, down: true)
        case .leftMouseUp, .rightMouseUp, .otherMouseUp: return button(e, down: false)
        case .scrollWheel: return wheel(e)
        default: return true
        }
    }

    // MARK: 넘어가기·돌아오기

    private func enter(_ at: (side: Edge, f: Double)?, carrying offer: Msg? = nil, letGo: Bool = false) {
        push = 0
        guard connected, state.screen != nil else { if at == nil { onBlocked?(.notConnected) }; return }
        guard !secureInput() else { onBlocked?(.secureInput); return }
        guard offer != nil || letGo || !buttonsDown() else { return }
        _ = frame(screens()); wheelX = 0; wheelY = 0
        cursor.hold()
        if case .dragOffer(let id, _)? = offer { carried = id; send(offer!) }
        incoming = nil; probed = false
        state.enter(at: at?.f, side: at?.side, carrying: offer != nil).forEach(send)
        if offer != nil || letGo { onCarryOut?() }
        tidy = letGo
        onRemote?(true)
    }

    private func leave(at p: CGPoint?) {
        guard state.remote else { return }
        if let m = marking { marking = nil; m.report(nil) }
        // 놓기 전에 돌아오면 끌고 간 파일은 없던 일이 된다
        if state.dragging, let id = carried { send(.dragCancel(id)) }
        if carried != nil || tidy { onCarryEnd?() }
        carried = nil; incoming = nil; probed = false; tidy = false
        state.leave().forEach(send)
        push = 0
        cursor.release(at: p)
        onRemote?(false)
    }

    /// 윈도우 화면 끝을 밀어 돌아온다. 윈도우 파일을 끌고 있으면 그대로 들고 온다.
    private func comeBack() {
        let p = returnPoint(), files = state.dragging ? incoming : nil
        leave(at: p)
        if let f = files { onCarryIn?(f.id, f.items, p) }
    }

    /// 윈도우에서 온 끌기 소식.
    func receive(_ m: Msg) {
        switch m {
        case .canFiles: filesOK = true
        case .dragOffer(let id, let items):
            guard state.remote, carried == nil, state.holding, probed else { return }
            incoming = (id, items); state.dragging = true
            if state.wantsBack { comeBack() }          // 답을 기다리는 동안 이미 충분히 밀었음
        case .dragCancel(let id):
            if incoming?.id == id { incoming = nil; state.dragging = false; probed = false }
        default: break
        }
    }

    /// 윈도우에서 밀고 나온 자리와 같은 높이의 맥 자리.
    private func returnPoint() -> CGPoint? {
        let all = screens()
        return frame(all).flatMap { Layout.back(state.pushSide, state.fraction, screens: all, guest: $0) }
    }

    // MARK: 입력 종류별

    private func key(_ e: CGEvent, down: Bool) -> Bool {
        let kc = UInt16(e.getIntegerValueField(.keyboardEventKeycode))
        if !down, hotkeyHeld, kc == KeyMap.toggleKeyCode { hotkeyHeld = false; return false }
        if down, kc == KeyMap.toggleKeyCode, hotkeyHeld || KeyMap.isToggleHotkey(keyCode: kc, flags: e.flags) {
            if !hotkeyHeld, e.getIntegerValueField(.keyboardEventAutorepeat) == 0 { hotkeyHeld = true; toggle() }
            return false
        }
        guard state.remote else { return true }
        if marking != nil { if down, kc == 53 { leave(at: nil) }; return false }      // 높이 맞추기 중: Esc는 그만두기, 다른 키는 보내지 않는다
        if secureInput() { leave(at: nil); onBlocked?(.secureInput); return true }
        guard let u = KeyMap.usage(forKeyCode: kc) else { return !down }
        return forward(state.key(usage: u, down: down))
    }

    private func modifier(_ e: CGEvent) -> Bool {
        guard state.remote else { return true }
        let kc = UInt16(e.getIntegerValueField(.keyboardEventKeycode))
        guard let u = KeyMap.usage(forKeyCode: kc) else { return true }
        if kc == KeyMap.capsLock {                  // 맥은 Caps Lock을 "바뀜" 한 번으로만 알려 준다
            return forward(state.key(usage: u, down: true) + state.key(usage: u, down: false))
        }
        return forward(state.key(usage: u, down: KeyMap.isDown(modifier: kc, flags: e.flags)))
    }

    /// 보낼 것이 없으면 넘어오기 전에 맥에서 눌린 키이므로 맥에 돌려준다.
    private func forward(_ msgs: [Msg]) -> Bool { msgs.forEach(send); return msgs.isEmpty }

    private func move(_ e: CGEvent, dragging: Bool) -> Bool {
        let dx = Double(e.getIntegerValueField(.mouseEventDeltaX)), dy = Double(e.getIntegerValueField(.mouseEventDeltaY))
        if state.remote {
            if cursor.keep(e.location), marking == nil {
                // 맥이 화면을 차지했다(미션 컨트롤 등). 윈도우를 쓰는 채로 두면 맥 포인터가 같이 움직이므로 맥으로 돌아온다
                Log.write("포인터", "맥이 포인터를 가져가 맥으로 돌아옴")
                leave(at: nil); return true
            }
            let r = state.move(dx: dx, dy: dy)
            r.msgs.forEach(send)
            if marking != nil { return false }
            if r.returnToMac { comeBack(); return false }
            if state.push == 0 {
                probed = false
                // 끝에서 물러났으면 윈도우 쪽에서 그 자리에 놓을 수 있게 비켜 달라고 알린다
                if let i = incoming { send(.dragCancel(i.id)); incoming = nil; state.dragging = false }
            }
            else if !probed, filesOK, carried == nil, state.holding { probed = true; send(.dragProbe) }
            return false
        }
        guard place.edge != .off, connected, !dragging || filesOK && e.type == .leftMouseDragged else { push = 0; return true }
        let all = screens()
        let d = CGVector(dx: dx, dy: dy)
        guard let g = frame(all) else { push = 0; return true }
        // 맞닿은 곳이 먼저고, 없으면 윈도우 쪽으로 트인 다른 모니터의 끝
        guard let c = Layout.cross(at: e.location, delta: d, screens: all, guest: g) ?? Layout.crossFar(at: e.location, delta: d, screens: all, guest: g) else { push = 0; return true }
        if c.side != pushSide { push = 0; pushSide = c.side }
        push += abs(c.side == .left || c.side == .right ? dx : dy)
        if push >= SwitchState.pushNeeded {
            let offer = dragging ? dragged() : nil
            // 창이나 글자를 끌 때는 넘어가지 않는다. 파일을 알아보는 사이에 손을 뗐어도 넘어가지 않는다(윈도우에 버튼이 눌린 채 남지 않게)
            // 윈도우에서 끌고 온 파일을 든 채 되돌아가면, 그 끌기는 내려놓고(파일은 윈도우 원래 자리에 그대로) 포인터만 넘어간다
            if dragging, offer == nil, buttonsDown(), letGo() { enter(c, letGo: true); return !state.remote }
            guard !dragging || offer != nil && buttonsDown() else { push = 0; return true }
            enter(c, carrying: offer)
        }
        return !state.remote
    }

    private func button(_ e: CGEvent, down: Bool) -> Bool {
        let n = e.getIntegerValueField(.mouseEventButtonNumber)      // 0 왼쪽 1 오른쪽 2 가운데 3 뒤로 4 앞으로
        guard state.remote else { if down, n == 0 { onPress?() }; return true }
        guard (0...4).contains(n) else { return !down }
        if let m = marking { if down, n == 0 { m.report(state.along(m.side)) }; return false }
        let pass = forward(state.button(UInt8(n + 1), down: down))
        if tidy, !down, n == 0 { tidy = false; onCarryEnd?() }
        if !state.dragging { if carried != nil { onCarryEnd?() }; carried = nil; incoming = nil }
        if !state.holding { probed = false }
        return pass
    }

    private func wheel(_ e: CGEvent) -> Bool {
        guard state.remote else { return true }
        // 부드러운 휠: 50포인트 = 윈도우 한 칸(120). 칸 단위 휠: 3줄 = 한 칸.
        let smooth = e.getIntegerValueField(.scrollWheelEventIsContinuous) != 0
        let y = Int(e.getIntegerValueField(smooth ? .scrollWheelEventPointDeltaAxis1 : .scrollWheelEventDeltaAxis1))
        let x = Int(e.getIntegerValueField(smooth ? .scrollWheelEventPointDeltaAxis2 : .scrollWheelEventDeltaAxis2))
        let unit = smooth ? 50 : 3
        wheelY += y * 120 * 150 / unit; wheelX -= x * 120 * 150 / unit     // 150 = 50과 3의 공배수
        let dy = wheelY / 150, dx = wheelX / 150
        guard dy != 0 || dx != 0 else { return false }
        wheelY -= dy * 150; wheelX -= dx * 150
        send(.wheel(dy: Int16(clamping: dy), dx: Int16(clamping: dx)))
        return false
    }
}
