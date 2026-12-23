import CoreGraphics
import Foundation

/// 맥 포인터를 붙잡고 놓는 일. 실제 구현은 app 쪽에 있다.
protocol CursorControl: AnyObject {
    func hold()
    /// 붙잡은 동안 마우스가 움직일 때마다 부른다.
    func keep(_ p: CGPoint)
    /// 놓는다. p가 있으면 그 자리로 옮긴다.
    func release(at p: CGPoint?)
}

enum Blocked { case notConnected, secureInput }

/// 맥에서 가로챈 입력을 맥에 둘지 윈도우로 보낼지 정한다. 한 스레드에서만 부른다.
final class Switcher {
    var place = Place(edge: .right) { didSet { state.edge = edge; push = 0 } }
    private var edge: Edge { place.edge }
    private var shift: Double { place.shift }
    var secureInput: () -> Bool = { false }
    var buttonsDown: () -> Bool = { false }
    var screens: () -> [CGRect] = { [] }
    var onBlocked: ((Blocked) -> Void)?
    var onRemote: ((Bool) -> Void)?
    /// 맥에서 왼쪽 버튼을 누름(그 뒤에 새로 끌기 시작한 파일인지 가리는 데 쓴다).
    var onPress: (() -> Void)?
    /// 맥에서 파일을 끌고 있으면 그 목록(dragOffer).
    var dragged: () -> Msg? = { nil }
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
    private var from: CGRect?                       // 넘어올 때 있던 맥 화면
    private var hotkeyHeld = false
    private var carried: UInt32?                    // 맥에서 끌고 간 파일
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

    /// 윈도우 배율(%).
    func setScale(_ percent: UInt16) { state.scale = Double(min(max(percent, 50), 500)) / 100 }
    private var guest: CGSize { CGSize(width: Double(state.screen?.w ?? 1) / state.scale, height: Double(state.screen?.h ?? 1) / state.scale) }

    func toggle() { if state.remote { leave(at: nil) } else { enter(nil, on: nil) } }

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

    private func enter(_ fraction: Double?, on screen: CGRect?, carrying offer: Msg? = nil) {
        push = 0
        guard connected, state.screen != nil else { if fraction == nil { onBlocked?(.notConnected) }; return }
        guard !secureInput() else { onBlocked?(.secureInput); return }
        guard offer != nil || !buttonsDown() else { return }
        from = screen; wheelX = 0; wheelY = 0
        cursor.hold()
        if case .dragOffer(let id, _)? = offer { carried = id; send(offer!) }
        incoming = nil; probed = false
        state.enter(at: fraction, carrying: offer != nil).forEach(send)
        if offer != nil { onCarryOut?() }
        onRemote?(true)
    }

    private func leave(at p: CGPoint?) {
        guard state.remote else { return }
        // 놓기 전에 돌아오면 끌고 간 파일은 없던 일이 된다
        if state.dragging, let id = carried { send(.dragCancel(id)) }
        if carried != nil { onCarryEnd?() }
        carried = nil; incoming = nil; probed = false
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

    private func returnPoint() -> CGPoint? {
        let all = screens()
        // 밀지 않았으면 끝의 비율대로, 밀어 놓았으면 같은 높이로 넘어가고 돌아온다
        if shift != 0 { return EdgeGeometry.back(state.fraction, screens: all, edge: edge, shift: shift, guest: guest) }
        let r = from.flatMap { f in all.first { $0 == f } } ?? {
            switch edge {
            case .right: return all.max { $0.maxX < $1.maxX }
            case .left: return all.min { $0.minX < $1.minX }
            case .top: return all.min { $0.minY < $1.minY }
            case .bottom: return all.max { $0.maxY < $1.maxY }
            case .off: return nil
            }
        }()
        return r.map { EdgeGeometry.point(on: $0, edge: edge, fraction: state.fraction) }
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
            cursor.keep(e.location)
            let r = state.move(dx: dx, dy: dy)
            r.msgs.forEach(send)
            if r.returnToMac { comeBack(); return false }
            if state.push == 0 {
                probed = false
                // 끝에서 물러났으면 윈도우 쪽에서 그 자리에 놓을 수 있게 비켜 달라고 알린다
                if let i = incoming { send(.dragCancel(i.id)); incoming = nil; state.dragging = false }
            }
            else if !probed, filesOK, carried == nil, state.holding { probed = true; send(.dragProbe) }
            return false
        }
        guard edge != .off, connected, !dragging || filesOK && e.type == .leftMouseDragged else { push = 0; return true }
        let all = screens()
        guard let f = EdgeGeometry.crossing(at: e.location, delta: CGVector(dx: dx, dy: dy), screens: all, edge: edge) else { push = 0; return true }
        push += abs(edge == .left || edge == .right ? dx : dy)
        if push >= SwitchState.pushNeeded {
            let offer = dragging ? dragged() : nil
            // 창이나 글자를 끌 때는 넘어가지 않는다. 파일을 알아보는 사이에 손을 뗐어도 넘어가지 않는다(윈도우에 버튼이 눌린 채 남지 않게)
            guard !dragging || offer != nil && buttonsDown() else { push = 0; return true }
            enter(shift == 0 ? f : EdgeGeometry.level(e.location, screens: all, edge: edge, shift: shift, guest: guest), on: all.first { $0.contains(e.location) }, carrying: offer)
        }
        return !state.remote
    }

    private func button(_ e: CGEvent, down: Bool) -> Bool {
        let n = e.getIntegerValueField(.mouseEventButtonNumber)      // 0 왼쪽 1 오른쪽 2 가운데 3 뒤로 4 앞으로
        guard state.remote else { if down, n == 0 { onPress?() }; return true }
        guard (0...4).contains(n) else { return !down }
        let pass = forward(state.button(UInt8(n + 1), down: down))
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
