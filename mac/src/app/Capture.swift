import AppKit
import Carbon

/// 맥 포인터를 숨기고 제자리에 묶는다.
private final class MacCursor: CursorControl {
    private var parked = CGPoint.zero
    private var slipped = 0, hidden = 0, far = 0.0
    private var streak = 0, closed = 0, wait = 0.0      // 숨겨도 포인터가 잇달아 다시 보인 횟수, 미션 컨트롤을 닫은 횟수, 다시 셀 때
    private var again = 0.0                 // 다음에 다시 숨기고 묶을 때
    private var byDock = false              // Dock 자리에서 넘어가 묶는 자리를 옮겼는지
    /// 포인터가 보이는지(맥이 더는 공개하지 않는 기능이라, 없으면 다시 숨기지 않는다).
    private let visible: (@convention(c) () -> Int32)? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGCursorIsVisible").map { unsafeBitCast($0, to: (@convention(c) () -> Int32).self) }

    init() {
        // 뒤에 떠 있는 앱도 포인터를 숨길 수 있게 한다(공개되지 않은 기능이라, 없으면 포인터가 멈춘 채 보이기만 한다)
        typealias Main = @convention(c) () -> Int32
        typealias SetProp = @convention(c) (Int32, Int32, CFString, CFTypeRef) -> Int32
        let lib = UnsafeMutableRawPointer(bitPattern: -2)
        if let a = dlsym(lib, "CGSMainConnectionID"), let b = dlsym(lib, "CGSSetConnectionProperty") {
            let id = unsafeBitCast(a, to: Main.self)()
            _ = unsafeBitCast(b, to: SetProp.self)(id, id, "SetsCursorInBackground" as CFString, kCFBooleanTrue)
        }
        // 맥은 포인터를 옮겨 놓으면(돌아올 때) 그 뒤 0.25초 동안 진짜 마우스를 멈춘다(기본값). 돌아온 직후 한 박자 쉬지 않게 그 멈춤을 끈다
        typealias SetInterval = @convention(c) (Double) -> Int32
        if let f = dlsym(lib, "CGSetLocalEventsSuppressionInterval") { _ = unsafeBitCast(f, to: SetInterval.self)(0) }
    }

    /// 자동으로 숨는 Dock은 포인터가 그 변 끝에 있는 동안 올라와 있고, 올라와 있는 동안 맥이 포인터를 다시 보이게 한다(윈도우를 쓰는데 맥 포인터가 보임).
    /// 그 변에서 Dock 높이만큼 떨어진 자리를 돌려준다. 끌고 넘어가는 중에는 옮기지 않는다(끌기가 그 자리에서 이어진다).
    private static func clearOfDock(_ p: CGPoint) -> CGPoint {
        guard !CGEventSource.buttonState(.combinedSessionState, button: .left), let d = UserDefaults(suiteName: "com.apple.dock") else { return p }
        var ids = [CGDirectDisplayID](repeating: 0, count: 16), n: UInt32 = 0
        CGGetActiveDisplayList(16, &ids, &n)
        guard let r = ids.prefix(Int(n)).map(CGDisplayBounds).first(where: { $0.contains(p) }) else { return p }
        // 아이콘 크기(가리키면 커지는 크기까지)에 여유를 더한다
        let size = max(d.double(forKey: "tilesize"), d.bool(forKey: "magnification") ? d.double(forKey: "largesize") : 0)
        let gap = (size > 0 ? size : 64) + 40
        var q = p
        switch d.string(forKey: "orientation") ?? "bottom" {
        case "left": q.x = max(p.x, min(r.minX + gap, r.midX))
        case "right": q.x = min(p.x, max(r.maxX - gap, r.midX))
        default: q.y = min(p.y, max(r.maxY - gap, r.midY))
        }
        return q
    }

    func hold() {
        let at = CGEvent(source: nil)?.location ?? .zero
        parked = MacCursor.clearOfDock(at)
        // Dock 자리에서 넘어갔으면 포인터가 다시 보이는 것은 Dock 때문이지 미션 컨트롤이 아니다. Esc를 보내지 않는다
        byDock = parked != at
        CGAssociateMouseAndMouseCursorPosition(0)
        if byDock { CGWarpMouseCursorPosition(parked); Log.write("포인터", "Dock 자리라 \(Int(hypot(parked.x - at.x, parked.y - at.y)))px 떨어진 곳에 묶음") }
        CGDisplayHideCursor(CGMainDisplayID())
        again = CACurrentMediaTime() + 0.5
        slipped = 0; hidden = 1; far = 0; streak = 0; closed = 0; wait = 0
    }
    /// 묶어 둔 포인터가 움직였으면 맥이 묶음을 풀어 버린 것이다(윈도우를 쓰는데 맥 포인터가 같이 움직임). 다시 묶고 숨긴다.
    func keep(_ p: CGPoint) {
        // 신호에 적힌 자리는 묶여 있어도 매번 달라진다. 풀렸는지는 포인터가 실제로 있는 자리로 가린다
        if let real = CGEvent(source: nil)?.location, abs(real.x - parked.x) > 2 || abs(real.y - parked.y) > 2 {
            slipped += 1; far = max(far, hypot(real.x - parked.x, real.y - parked.y))
            CGAssociateMouseAndMouseCursorPosition(0)
            CGWarpMouseCursorPosition(parked)
            if visible?() ?? 0 != 0 { CGDisplayHideCursor(CGMainDisplayID()); hidden += 1 }
        }
        // 맥이 포인터가 보이는지를 늘 바르게 알려 주지는 않는다. 다른 앱이 포인터를 다시 보이게 하거나 묶음을 풀어도 오래가지 않게, 0.5초마다 묻지 않고 다시 숨기고 묶는다
        // (숨긴 횟수만큼 돌아올 때 되돌린다)
        let now = CACurrentMediaTime()
        if now >= again {
            again = now + 0.5
            CGAssociateMouseAndMouseCursorPosition(0)
            if hidden < 1000 { CGDisplayHideCursor(CGMainDisplayID()); hidden += 1 }
        }
        if visible?() ?? 0 != 0 { streak += 1; CGDisplayHideCursor(CGMainDisplayID()); hidden += 1 } else { streak = 0 }
        if abs(p.x - parked.x) > 2 || abs(p.y - parked.y) > 2 { CGWarpMouseCursorPosition(parked) }
        // 숨겨도 열 번 잇달아 다시 보이면 맥이 화면을 차지한 것이다(미션 컨트롤). 그대로 두면 맥 포인터가 같이 움직이므로 Esc를 보내 닫는다.
        // 평소에는 한 번도 다시 보이지 않는다. 닫히는 동안에는 세지 않고, 넘어가 있는 동안 두 번까지만 한다
        if streak >= 10, closed < 2, now >= wait, !byDock {
            streak = 0; closed += 1; wait = now + 1
            Synthetic.key(53)
            Log.write("포인터", "맥이 포인터를 다시 보이게 해(미션 컨트롤) 닫음")
        }
    }
    func release(at p: CGPoint?) {
        CGWarpMouseCursorPosition(p ?? parked)
        CGAssociateMouseAndMouseCursorPosition(1)
        for _ in 0..<hidden { CGDisplayShowCursor(CGMainDisplayID()) }
        if slipped > 0 { Log.write("포인터", "윈도우를 쓰는 동안 맥 포인터가 \(slipped)번 풀려 다시 묶음(가장 멀리 \(Int(far))px)") }
    }
}

/// 맥의 마우스·키보드를 가로챈다. 메뉴나 창 때문에 마우스가 버벅이지 않게 전용 스레드에서 돈다.
final class Capture: NSObject {
    var onBlocked: ((Blocked) -> Void)?
    var onRemote: ((Bool) -> Void)?
    /// 마우스가 다른 맥 모니터로 옮겨 감.
    var onScreen: ((CGRect) -> Void)?
    /// 손쉬운 사용 권한이 있는지.
    var onReady: ((Bool) -> Void)?

    private let switcher: Switcher
    private var loop: CFRunLoop!
    private var tap: CFMachPort?
    private var screens: [CGRect] = []             // tick마다 새로 읽는다(마우스가 움직일 때마다 묻지 않게)
    private var pointer: CGRect?                   // 마우스가 있는 모니터
    private var activity: NSObjectProtocol?
    private let health = Health()
    private var since = 0.0                        // 윈도우로 넘어간 때

    init(link: Link) {
        switcher = Switcher(send: { link.send($0) }, cursor: MacCursor())
        super.init()
        switcher.secureInput = { IsSecureEventInputEnabled() }
        switcher.buttonsDown = {
            (0..<5).contains { CGEventSource.buttonState(.combinedSessionState, button: CGMouseButton(rawValue: $0)!) }
        }
        switcher.screens = { [unowned self] in screens }
        switcher.onBlocked = { [weak self] b in
            Log.write("못 넘어감", b == .secureInput ? "맥이 비밀번호 입력 중" : "연결 안 됨")
            DispatchQueue.main.async { self?.onBlocked?(b) }
        }
        link.health = health
        switcher.onRemote = { [weak self] on in
            Log.write(on ? "윈도우로 넘어감" : "맥으로 돌아옴")
            if let me = self {
                // 넘어가 있던 동안 어디서 늦어졌는지 한 줄로 남긴다(횟수와 시간만)
                let s = me.health.take(), t = CACurrentMediaTime()
                if on { me.since = t } else { Log.write("점검", Health.line(s, seconds: t - me.since)) }
                link.setBusy(on)
            }
            DispatchQueue.main.async { self?.onRemote?(on) }
        }
        startThread()
    }

    private func startThread() {
        let ready = DispatchSemaphore(value: 0)
        let t = Thread { [self] in
            loop = CFRunLoopGetCurrent()
            let timer = Timer(timeInterval: 0.25, repeats: true) { [self] _ in tick() }
            RunLoop.current.add(timer, forMode: .common)
            ready.signal()
            CFRunLoopRun()
        }
        t.name = "ieum.capture"; t.qualityOfService = .userInteractive
        t.start()
        ready.wait()
    }

    /// 콜백을 모두 붙인 뒤에 부른다.
    func start() {
        run { self.active = true }
        if !AXIsProcessTrusted() {
            Log.write("권한", "손쉬운 사용 권한 기다리는 중")
            onReady?(false)
            AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        }
    }

    /// 앱이 꺼질 때: 맥 입력을 반드시 돌려놓는다.
    func stop() {
        let done = DispatchSemaphore(value: 0)
        run { [self] in switcher.setConnected(false); removeTap(); done.signal() }
        _ = done.wait(timeout: .now() + 1)
    }

    func toggle() { run { self.switcher.toggle() } }
    func setPlace(_ p: Place) { run { self.switcher.place = p } }
    /// 높이 맞추기에 쓰는 것들. 결과는 메인 스레드로 알려 준다.
    func layout(_ done: @escaping ((screens: [CGRect], frame: CGRect, guest: CGSize)?) -> Void) { run { let v = self.switcher.layout(); DispatchQueue.main.async { done(v) } } }
    func mark(_ side: Edge, at f: Double, _ report: @escaping (Double?) -> Void) { run { self.switcher.mark(side, at: f) { v in DispatchQueue.main.async { report(v) } } } }
    func endMark(at p: CGPoint?) { run { self.switcher.endMark(at: p) } }
    func setScale(_ percent: UInt16) { run { self.switcher.setScale(percent) } }
    func receive(_ m: Msg) { run { self.switcher.receive(m) } }
    /// 파일 끌기에 쓰는 일들. 모두 입력을 가로채는 스레드에서 불리므로 오래 걸리면 안 된다.
    func setDrag(press: @escaping () -> Void, files: @escaping () -> Msg?, letGo: @escaping () -> Bool, carryOut: @escaping () -> Void, carryEnd: @escaping () -> Void, carryIn: @escaping (UInt32, [DragItem], CGPoint?) -> Void, swallow: @escaping (CGEventType, CGEvent) -> Bool) {
        run { [switcher] in switcher.onPress = press; switcher.dragged = files; switcher.letGo = letGo; switcher.onCarryOut = carryOut; switcher.onCarryEnd = carryEnd; switcher.onCarryIn = carryIn; switcher.swallow = swallow }
    }
    func setConnected(_ on: Bool) { run { self.switcher.setConnected(on) } }
    func setScreen(width: Int32, height: Int32) { run { self.switcher.setScreen(width: width, height: height) } }

    private func run(_ f: @escaping () -> Void) {
        CFRunLoopPerformBlock(loop, CFRunLoopMode.commonModes.rawValue, f)
        CFRunLoopWakeUp(loop)
    }

    private var ticks = 0, active = false
    private func tick() {
        guard active else { return }
        switcher.poll()
        var ids = [CGDirectDisplayID](repeating: 0, count: 16), n: UInt32 = 0
        CGGetActiveDisplayList(16, &ids, &n)
        screens = ids.prefix(Int(n)).map(CGDisplayBounds)
        if !switcher.remote, let p = CGEvent(source: nil)?.location, let r = screens.first(where: { $0.contains(p) }), r != pointer {
            pointer = r
            DispatchQueue.main.async { self.onScreen?(r) }
        }
        ticks += 1
        guard ticks % 8 == 1 else { return }          // 2초에 한 번 권한 확인
        let trusted = AXIsProcessTrusted()
        if trusted, tap == nil { addTap() }
        else if !trusted, tap != nil {
            Log.write("권한", "손쉬운 사용 권한이 꺼짐")
            if switcher.remote { switcher.toggle() }
            removeTap()
            DispatchQueue.main.async { self.onReady?(false) }
        }
    }

    private func addTap() {
        let types: [CGEventType] = [.keyDown, .keyUp, .flagsChanged, .mouseMoved, .leftMouseDown, .leftMouseUp, .leftMouseDragged,
            .rightMouseDown, .rightMouseUp, .rightMouseDragged, .otherMouseDown, .otherMouseUp, .otherMouseDragged, .scrollWheel]
        let mask = types.reduce(CGEventMask(0)) { $0 | 1 << $1.rawValue }
        let callback: CGEventTapCallBack = { _, type, event, me in
            let c = Unmanaged<Capture>.fromOpaque(me!).takeUnretainedValue()
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if type == .tapDisabledByTimeout, c.switcher.remote { c.health.timeout() }
                if let t = c.tap { CGEvent.tapEnable(tap: t, enable: true) }
                return Unmanaged.passUnretained(event)
            }
            if Synthetic.isOurs(event) { return Unmanaged.passUnretained(event) }
            guard c.switcher.remote else { return c.switcher.handle(type, event) ? Unmanaged.passUnretained(event) : nil }
            let began = CACurrentMediaTime(), pass = c.switcher.handle(type, event), now = CACurrentMediaTime()
            let move = type == .mouseMoved || type == .leftMouseDragged || type == .rightMouseDragged || type == .otherMouseDragged
            c.health.event(took: (now - began) * 1000, move: move, at: now)
            return pass ? Unmanaged.passUnretained(event) : nil
        }
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                        eventsOfInterest: mask, callback: callback, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return }
        CFRunLoopAddSource(loop, CFMachPortCreateRunLoopSource(nil, t, 0), .commonModes)
        tap = t
        // 맥이 이 앱을 재우면 마우스 전체가 버벅이므로 막는다(맥 잠자기는 막지 않음)
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical], reason: "입력 넘기기")
        Log.write("입력", "가로챌 준비됨")
        DispatchQueue.main.async { self.onReady?(true) }
    }

    private func removeTap() {
        guard let t = tap else { return }
        CGEvent.tapEnable(tap: t, enable: false)
        CFMachPortInvalidate(t)
        tap = nil
        if let a = activity { ProcessInfo.processInfo.endActivity(a); activity = nil }
    }
}
