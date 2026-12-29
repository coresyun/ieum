import AppKit
import UniformTypeIdentifiers

/// 이음이 스스로 만든 마우스 신호. 가로채지 않고 그대로 흘려보낸다.
enum Synthetic {
    static let mark: Int64 = 0x4945_554D            // "IEUM"
    static func isOurs(_ e: CGEvent) -> Bool { e.getIntegerValueField(.eventSourceUserData) == mark }
    /// 맥은 가짜 신호가 들어오면 그 뒤 0.25초 동안 진짜 마우스·키보드를 멈춘다(기본값). 넘어간 직후 포인터가 굳지 않게 그 멈춤을 끈다.
    private static let source: CGEventSource? = {
        let s = CGEventSource(stateID: .hidSystemState)
        s?.localEventsSuppressionInterval = 0
        let all: CGEventFilterMask = [.permitLocalMouseEvents, .permitLocalKeyboardEvents, .permitSystemDefinedEvents]
        s?.setLocalEventsFilterDuringSuppressionState(all, state: .eventSuppressionStateSuppressionInterval)
        s?.setLocalEventsFilterDuringSuppressionState(all, state: .eventSuppressionStateRemoteMouseDrag)
        return s
    }()
    /// 키를 한 번 눌렀다 뗀다.
    static func key(_ code: CGKeyCode) {
        for down in [true, false] {
            guard let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { return }
            e.flags = []
            e.setIntegerValueField(.eventSourceUserData, value: mark)
            e.post(tap: .cghidEventTap)
        }
    }
    static func mouse(_ t: CGEventType, _ p: CGPoint) {
        guard let e = CGEvent(mouseEventSource: source, mouseType: t, mouseCursorPosition: p, mouseButton: .left) else { return }
        e.setIntegerValueField(.mouseEventClickState, value: 1)
        post(e)
    }
    private static func post(_ e: CGEvent) { e.setIntegerValueField(.eventSourceUserData, value: mark); e.post(tap: .cgSessionEventTap) }
}

/// 마우스 바로 아래에 잠깐 까는 보이지 않는 창.
private final class Pad: NSPanel {
    private let wide: Bool
    /// wide면 모든 화면을 덮는다(누른 채 움직이는 포인터를 받을 때). 아니면 p 둘레만 덮는다.
    init(at p: CGPoint, view: NSView, wide: Bool = false) {
        self.wide = wide
        super.init(contentRect: Pad.rect(p, wide), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        level = .popUpMenu; collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = false; backgroundColor = NSColor(white: 1, alpha: 0.005); hasShadow = false
        ignoresMouseEvents = false                  // 투명해도 마우스를 받는다
        contentView = view
    }
    override func constrainFrameRect(_ f: NSRect, to s: NSScreen?) -> NSRect { f }      // 화면 끝에 걸쳐도 밀려나지 않게
    /// CG 좌표(왼쪽 위 기준)를 AppKit 좌표(왼쪽 아래 기준)로 바꾼, p 둘레의 자리. wide면 모든 화면:
    /// 손이 버튼을 누른 채 계속 움직이면, 둘레에만 깐 창은 옮겨지기 전에 포인터가 벗어나 누름이 빗나간다.
    static func rect(_ p: CGPoint, _ wide: Bool) -> NSRect {
        if wide { return NSScreen.screens.reduce(NSRect.null) { $0.union($1.frame) } }
        let top = NSScreen.screens.first?.frame.maxY ?? 0, r: CGFloat = 60
        return NSRect(x: p.x - r, y: top - p.y - r, width: r * 2, height: r * 2)
    }
    /// CG 좌표(왼쪽 위 기준)의 점을 이 창 안의 자리로.
    func spot(_ p: CGPoint) -> NSPoint { convertPoint(fromScreen: NSPoint(x: p.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - p.y)) }
    func center(at p: CGPoint) { setFrame(Pad.rect(p, wide), display: false) }
}

/// 윈도우로 넘어간 맥의 끌기를 받아서 끝내는 자리. 받기만 하고 아무것도 하지 않는다(파일은 제자리에 남는다).
/// 아무도 받지 않으면 맥이 끌던 그림을 원래 자리로 날려 보내는데, 화면 끝에서 그림이 튀어 돌아가는 것처럼 보인다.
private final class Sink: NSView {
    override init(frame: NSRect) { super.init(frame: frame); registerForDraggedTypes([.fileURL]) }
    required init?(coder: NSCoder) { nil }
    /// 복사로만 받는다(옮기기로 받으면 끌던 프로그램이 원본을 지울 수 있다). 이음이 스스로 시작한 끌기는 받지 않는다: 그쪽은 받지 않아야 없던 일이 된다.
    private func op(_ s: NSDraggingInfo) -> NSDragOperation { s.draggingSource == nil && s.draggingSourceOperationMask.contains(.copy) ? .copy : [] }
    override func draggingEntered(_ s: NSDraggingInfo) -> NSDragOperation { op(s) }
    override func draggingUpdated(_ s: NSDraggingInfo) -> NSDragOperation { op(s) }
    override func performDragOperation(_ s: NSDraggingInfo) -> Bool { true }
}

/// 맥에서 끌고 있는 파일을 알아내고, 윈도우로 넘어가면 맥 쪽 끌기를 끝낸다.
final class DragOut {
    private let q = DispatchQueue(label: "ieum.drag", qos: .userInteractive)
    private let board = NSPasteboard(name: .drag)
    private var before = -1, used = true
    private var pad: Pad?                           // 메인에서만 쓴다

    /// 왼쪽 버튼을 누른 순간. 그 뒤에 번호가 바뀌면 새로 끌기 시작한 것이다.
    func press() { q.async { [self] in before = board.changeCount; used = false } }

    /// 이음이 윈도우 파일로 맥의 끌기를 시작함. 거기 실린 받아 둔 경로는 끌기가 끝난 뒤에도 남으므로, 다음에 버튼을 새로 누를 때까지는 맥에서 끄는 파일로 치지 않는다.
    func ours() { q.async { [self] in used = true } }

    func files() -> [URL]? {
        q.sync {
            guard !used, board.changeCount != before,
                  let u = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !u.isEmpty else { return nil }
            used = true                             // 한 번 누른 동안에는 한 번만 넘긴다
            return u
        }
    }

    /// 받기만 하는 창을 마우스 아래에 깔고 거기서 놓은 것으로 만든다. 파일은 제자리에 남는다.
    /// 창은 finish()까지 둔다: 맥의 끌기가 혹시 안 끝났더라도 엉뚱한 곳에 놓이지 않게.
    func cancel(at p: CGPoint) {
        DispatchQueue.main.async { [self] in
            pad?.orderOut(nil)
            let new = Pad(at: p, view: Sink())
            pad = new
            new.orderFrontRegardless()
            let steps: [(Double, () -> Void)] = [
                (0.08, { Synthetic.mouse(.leftMouseDragged, CGPoint(x: p.x + 1, y: p.y)); Synthetic.mouse(.leftMouseDragged, p) }),
                (0.12, { Synthetic.mouse(.leftMouseUp, p) }),
            ]
            for (t, f) in steps { DispatchQueue.main.asyncAfter(deadline: .now() + t) { [weak self] in if self?.pad === new { f() } } }
        }
    }

    /// 윈도우에 놓았거나 놓지 않고 돌아옴. 맥의 끌기가 남아 있으면 지금 마우스 자리의 받지 않는 창에 놓아 끝낸다.
    func finish() {
        DispatchQueue.main.async { [self] in
            guard let old = pad else { return }
            pad = nil
            let p = CGEvent(source: nil)?.location ?? .zero
            old.center(at: p)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { Synthetic.mouse(.leftMouseUp, p) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { old.orderOut(nil) }
        }
    }
}

/// 윈도우에서 끌고 온 파일을 받아 두는 자리. 첨부 창처럼 실제 파일이 있어야 받는 곳에 놓을 수 있게 한다.
enum Drops {
    static let root = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Ieum/받은 파일", isDirectory: true)
    static func make() -> URL? {
        let d = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        return (try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)) != nil ? d : nil
    }
    /// 일주일 지난 것을 지운다.
    static func prune() {
        let old = Date().addingTimeInterval(-7 * 86400)
        for d in (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] {
            if let t = try? d.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, t < old { try? FileManager.default.removeItem(at: d) }
        }
    }
}

/// 놓는 곳이 고르게 두 가지로 건넨다: 놓은 폴더에 만들어 주겠다는 약속(Finder 등)과, 받아 둔 파일의 실제 경로(첨부 창 등).
private final class Promise: NSFilePromiseProvider {
    var file: URL?
    override func writableTypes(for b: NSPasteboard) -> [NSPasteboard.PasteboardType] { super.writableTypes(for: b) + (file == nil ? [] : [.fileURL]) }
    override func writingOptions(forType t: NSPasteboard.PasteboardType, pasteboard b: NSPasteboard) -> NSPasteboard.WritingOptions {
        t == .fileURL ? [] : super.writingOptions(forType: t, pasteboard: b)
    }
    override func pasteboardPropertyList(forType t: NSPasteboard.PasteboardType) -> Any? {
        if t == .fileURL, let f = file { return (f as NSURL).pasteboardPropertyList(forType: t) }
        return super.pasteboardPropertyList(forType: t)
    }
}

/// 윈도우에서 끌고 온 파일을 맥에서 이어서 끈다. 넘어오는 순간부터 받아 두기 시작하고, 놓으면 받아 둔 것을 그 자리에 준다.
/// 놓을 때 아직 다 못 받았으면 다 받을 때까지 놓기를 미룬다: 첨부 창은 놓는 즉시 파일을 읽기 때문이다.
final class DragIn: NSObject, NSDraggingSource, NSFilePromiseProviderDelegate {
    private final class Grip: NSView {
        var onDown: ((NSEvent) -> Void)?
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with e: NSEvent) { let f = onDown; onDown = nil; f?(e) }
    }

    private let receiver: FileReceiver
    private let cancelled: (UInt32) -> Void
    private let writes = OperationQueue()
    private var pad: Pad?, id: UInt32 = 0, items: [DragItem] = []
    private var pressed: CGPoint?                   // 가짜로 눌러 둔 자리(끌기가 시작되면 비운다)
    private var dir: URL?, files: [URL] = [], left = 0      // 받아 두는 폴더, 항목마다 받아 둘 자리, 아직 덜 받은 항목 수
    private let lock = NSLock()
    private var held = false                        // 지금 맥에서 윈도우 파일을 끌고 있다(lock 안에서)
    private var ready = false                       // 다 받아 두었다(lock 안에서)
    private var waiting: CGPoint?                   // 손은 뗐지만 다 받을 때까지 놓기를 미루는 중. 손을 뗀 자리(lock 안에서)

    private var alive = false                       // 맥의 끌기가 아직 끝나지 않았다. 내려놓은 뒤에도 잠깐 남는다(lock 안에서)

    /// 윈도우 파일로 시작한 맥의 끌기가 남아 있는지. 거기 실린 받아 둔 경로를 맥에서 새로 끌기 시작한 파일로 잘못 알지 않게 하는 데 쓴다.
    var carrying: Bool { lock.withLock { alive } }
    /// 맥에서 왼쪽 버튼을 새로 누름: 앞선 끌기는 끝난 것이다.
    func press() { lock.withLock { alive = false } }

    /// 입력을 가로채는 스레드에서 부른다. true면 그 신호를 삼킨다.
    /// 다 받기 전에 손을 떼면 그 뗌을 붙잡아 두고, 포인터를 그 자리에 묶은 채 기다린다. Esc를 누르면 그만둔다.
    func swallow(_ type: CGEventType, _ e: CGEvent) -> Bool {
        lock.lock(); defer { lock.unlock() }
        if waiting != nil {
            if type == .keyDown, e.getIntegerValueField(.keyboardEventKeycode) == 53 { DispatchQueue.main.async { [self] in abort("기다리다 그만둠") } }
            return type != .keyUp && type != .flagsChanged      // 떼는 키와 보조 키는 흘려보낸다(눌린 채 남지 않게)
        }
        guard type == .leftMouseUp, held, !ready else { return false }
        waiting = e.location
        CGAssociateMouseAndMouseCursorPosition(0)
        Log.write("파일", "다 받을 때까지 놓기를 미룸")
        DispatchQueue.main.async { [self] in moved = CACurrentMediaTime(); watch() }
        return true
    }

    private var moved = 0.0                         // 마지막으로 받기가 나아간 때(메인에서)
    /// 받기가 조금이라도 나아감. 메인에서.
    func progressed() { moved = CACurrentMediaTime() }
    /// 놓기를 미루는 동안 받기가 멈춰 있으면 그만둔다: 상대가 보내다 말아도 맥의 마우스가 묶인 채 남지 않게.
    private func watch() {
        guard lock.withLock({ waiting != nil }) else { return }
        if CACurrentMediaTime() - moved > 8 { return abort("받기가 멈춤") }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.watch() }
    }

    /// 입력을 가로채는 스레드에서 부른다. 윈도우 파일을 끌고 있었으면 true(이어서 맥의 끌기를 없던 일로 끝내야 한다).
    func letGo() -> Bool { lock.withLock { let h = held; held = false; return h } }

    init(receiver: FileReceiver, cancelled: @escaping (UInt32) -> Void) { self.receiver = receiver; self.cancelled = cancelled }

    /// 맥의 끌기를 시작한 직후에 부른다.
    var onBegan: (() -> Void)?
    private var spare: (pad: Pad, grip: Grip, at: Double)?      // 미리 깔아 둔 창과 깐 때

    /// 윈도우가 화면 끝에서 파일을 끌고 있다고 알려 옴. 넘어오자마자 끌기를 이을 수 있게 받을 창을 미리 깔아 둔다(마우스는 아직 받지 않는다). 메인에서.
    func prepare() {
        guard spare == nil, pad == nil else { return }
        let grip = Grip(), pad = Pad(at: .zero, view: grip, wide: true)
        pad.ignoresMouseEvents = true
        pad.orderFrontRegardless()
        spare = (pad, grip, CACurrentMediaTime())
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in if self?.spare?.pad === pad { self?.unprepare() } }      // 넘어오지 않으면 치운다
    }
    /// 넘어오지 않고 물러남. 메인에서.
    func unprepare() { spare?.pad.orderOut(nil); spare = nil }

    /// 메인에서 부른다. p는 마우스가 돌아온 자리(CG 좌표).
    func begin(_ id: UInt32, _ items: [DragItem], at p: CGPoint) {
        close(); stop()
        self.id = id; self.items = items
        guard let dir = Drops.make() else { Log.write("파일", "끌기를 잇지 못함(받아 둘 자리를 만들 수 없음)"); return cancelled(id) }
        // 넘어온 순간부터 받아 둔다. 다 받기 전에는 놓이지 않는다
        self.dir = dir; files = FileName.tops(items.map(\.name)).map { dir.appendingPathComponent($0) }; left = items.count
        lock.withLock { ready = false }
        for (i, u) in files.enumerated() {
            receiver.get(id, item: i, of: items.count, to: u) { [weak self] why in DispatchQueue.main.async { self?.got(dir, why) } }
        }
        // 창이 화면에 오른 뒤라야 누름이 창에 닿는다. 미리 깔아 둔 창이 있으면 기다리지 않는다
        let grip: Grip, pad: Pad, wait: Double
        if let s = spare { spare = nil; grip = s.grip; pad = s.pad; pad.ignoresMouseEvents = false; wait = max(0, 0.04 - (CACurrentMediaTime() - s.at)) }
        else { grip = Grip(); pad = Pad(at: p, view: grip, wide: true); pad.orderFrontRegardless(); wait = 0.04 }
        self.pad = pad
        grip.onDown = { [weak self, weak grip] e in if let self, let grip { self.start(e, grip) } }
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            guard let self, self.pad === pad else { return }
            // 그사이 손을 뗐으면 놓은 자리를 알 수 없으므로 없던 일로 한다
            guard CGEventSource.buttonState(.hidSystemState, button: .left) else { return self.giveUp("손을 먼저 뗌") }
            // 그사이 손이 움직였으면 지금 자리에서 누른다(옛 자리에서 누르면 포인터가 뒤로 튄다)
            let now = CGEvent(source: nil)?.location ?? p
            pad.center(at: now)
            Synthetic.mouse(.leftMouseDown, now); self.pressed = now
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self, weak grip] in
                guard let self, let grip, self.pad === pad, grip.onDown != nil else { return }
                // 가짜 누름이 창에 닿지 않았다. 무엇이 가로막았는지 적고, 손은 아직 누른 채이므로 신호 없이 바로 이어서 끈다
                let at = CGEvent(source: nil)?.location ?? now
                Log.write("파일", "누름이 전해지지 않아 바로 이어 끎")
                guard CGEventSource.buttonState(.hidSystemState, button: .left) else { return self.giveUp("손을 먼저 뗌") }
                pad.center(at: at)
                if let p = self.pressed { self.pressed = nil; Synthetic.mouse(.leftMouseUp, p) }
                guard let e = NSEvent.mouseEvent(with: .leftMouseDown, location: pad.spot(at), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: pad.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return self.giveUp("누름이 전해지지 않음") }
                grip.onDown = nil
                self.start(e, grip)
            }
        }
    }

    private func start(_ e: NSEvent, _ view: NSView) {
        guard CGEventSource.buttonState(.hidSystemState, button: .left) else { return giveUp("손을 먼저 뗌") }
        guard dir != nil, files.count == items.count else { return giveUp("받아 둔 것이 없음") }
        pressed = nil
        let at = view.convert(e.locationInWindow, from: nil)
        let drags = items.enumerated().map { i, item in
            let type = item.dir ? UTType.folder : UTType(filenameExtension: (item.name as NSString).pathExtension) ?? .data
            let promise = Promise(fileType: type.identifier, delegate: self)
            promise.file = files[i]
            promise.userInfo = Ticket(file: files[i], name: item.name)
            let d = NSDraggingItem(pasteboardWriter: promise)
            d.setDraggingFrame(NSRect(x: at.x - 40, y: at.y - 8, width: 48, height: 48), contents: NSWorkspace.shared.icon(for: type))
            return d
        }
        let s = view.beginDraggingSession(with: drags, event: e, source: self)
        s.draggingFormation = .pile
        s.animatesToStartingPositionsOnCancelOrFail = false
        pad?.ignoresMouseEvents = true              // 이음 창 위에 놓이지 않게
        lock.withLock { held = true; alive = true }
        onBegan?()
        Log.write("파일", "윈도우에서 \(items.count)개 끌고 옴")
    }

    private func giveUp(_ why: String) {
        Log.write("파일", "끌기를 잇지 못함(\(why))")
        if let p = pressed { pressed = nil; Synthetic.mouse(.leftMouseUp, p) }      // 가짜 누름은 짝을 맞춰 뗀다
        cancelled(id); close(); stop()
    }
    private func close() { pad?.orderOut(nil); pad = nil }

    /// 항목 하나를 다 받았거나 받지 못함. 메인에서.
    private func got(_ d: URL, _ why: CopyFailure?) {
        guard dir == d else { return }              // 이미 끝낸 끌기의 소식
        if why != nil { return abort("받지 못함") }
        left -= 1
        guard left == 0 else { return }
        let p = lock.withLock { () -> CGPoint? in ready = true; let p = waiting; waiting = nil; return p }
        guard let p else { return }
        // 미뤄 둔 놓기를 이제 한다
        CGAssociateMouseAndMouseCursorPosition(1)
        Synthetic.mouse(.leftMouseUp, p)
        Log.write("파일", "다 받아 놓음")
    }

    /// 끌기를 없던 일로 한다(받지 못했거나 기다리다 그만둠). 메인에서.
    private func abort(_ why: String) {
        guard dir != nil else { return }
        Log.write("파일", "끌기를 그만둠(\(why))")
        let (was, p) = lock.withLock { () -> (Bool, CGPoint?) in let r = (held, waiting); waiting = nil; return r }
        let id = id
        stop()
        if p != nil { CGAssociateMouseAndMouseCursorPosition(1) }
        guard was else {
            // 아직 맥의 끌기를 시작하지 않았다: 시작하려던 것도 거둔다(받아 둔 것 없이 끌기가 시작되지 않게)
            if let p = pressed { pressed = nil; Synthetic.mouse(.leftMouseUp, p) }
            close()
            return cancelled(id)
        }
        Synthetic.key(53)                           // Esc: 맥의 끌기를 놓지 않고 끝낸다
        // 손을 이미 뗀 채 기다리던 중이면 눌린 채로 남지 않게 뗌도 보낸다. 받아 둔 것은 지웠으므로 어디에도 놓이지 않는다
        if let p { DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { Synthetic.mouse(.leftMouseUp, p) } }
    }

    /// 받던 것을 멈추고 받아 둔 것을 지운다. 메인에서.
    private func stop() {
        guard let d = dir else { return }
        dir = nil; files = []; left = 0
        receiver.cancel()
        try? FileManager.default.removeItem(at: d)
    }

    func draggingSession(_ s: NSDraggingSession, sourceOperationMaskFor c: NSDraggingContext) -> NSDragOperation { .copy }
    func draggingSession(_ s: NSDraggingSession, endedAt p: NSPoint, operation: NSDragOperation) {
        let (was, stuck) = lock.withLock { () -> (Bool, Bool) in let r = (held, waiting != nil); held = false; alive = false; waiting = nil; return r }
        endMark = NSPasteboard(name: .drag).changeCount
        if stuck { CGAssociateMouseAndMouseCursorPosition(1) }      // 기다리는 사이에 끌기가 다른 까닭으로 끝남
        if was { Log.write("파일", operation == [] ? "맥에 놓았지만 놓은 곳이 받지 않음" : "맥에 놓음(놓은 곳이 받음)") }
        if operation == [] { cancelled(id); stop() } else { dir = nil; files = []; left = 0 }      // 놓았으면 받아 둔 것은 남긴다(일주일 뒤 지움)
        close()
    }

    private var endMark = -1                          // 이음의 끌기가 끝났을 때 끌기 보관함의 번호(메인에서)
    /// 앱이 꺼지기 직전에 부른다. 끌기 보관함에 이음이 실어 둔 파일 약속이 그대로 남아 있으면 비운다:
    /// 맥은 앱이 꺼질 때 남은 약속을 마저 처리하려 하는데, 받을 곳이 없는 약속에서 끝없이 기다려 앱이 꺼지지 않는다.
    func forget() {
        let b = NSPasteboard(name: .drag)
        if endMark >= 0, b.changeCount == endMark { b.clearContents() }
    }

    private struct Ticket { let file: URL, name: String }
    func filePromiseProvider(_ p: NSFilePromiseProvider, fileNameForType t: String) -> String {
        // 맥 파일 이름에는 /를 쓸 수 없고, 놓은 폴더 밖을 가리키는 이름(..)도 받지 않는다
        FileName.top((p.userInfo as? Ticket)?.name ?? "파일")
    }
    func operationQueue(for p: NSFilePromiseProvider) -> OperationQueue { writes }
    func filePromiseProvider(_ p: NSFilePromiseProvider, writePromiseTo url: URL, completionHandler done: @escaping (Error?) -> Void) {
        // 놓은 폴더에 만들어 달라고 함: 받아 둔 것을 그리로 옮긴다
        guard let t = p.userInfo as? Ticket else { return done(CocoaError(.fileWriteUnknown)) }
        do { try FileManager.default.moveItem(at: t.file, to: FileName.free(url)); Log.write("파일", "놓은 폴더로 옮김"); done(nil) } catch { Log.write("파일", "놓은 곳에 옮기지 못함"); done(error) }
    }
}

/// 파일 끌기에 관한 것을 한데 잇는다.
final class Files {
    private let sender: FileSender, receiver: FileReceiver
    private let out = DragOut(), into: DragIn, card = Card()

    init(link: Link, capture: Capture) {
        let sender = FileSender { link.send($0) }, receiver = FileReceiver { link.send($0) }
        self.sender = sender; self.receiver = receiver
        let into = DragIn(receiver: receiver) { link.send(.dragCancel($0)) }
        self.into = into
        into.onBegan = { [out] in out.ours() }
        link.onFile = { m in
            sender.receive(m); receiver.receive(m)
            switch m {
            case .canFiles: link.send(.canFiles); DispatchQueue.main.async { capture.receive(m) }      // 연결됐다는 소식 뒤에 닿게
            case .dragOffer: capture.receive(m); DispatchQueue.main.async { [into] in into.prepare() }
            case .dragCancel: capture.receive(m); DispatchQueue.main.async { [into] in into.unprepare() }
            default: break
            }
        }
        capture.setDrag(press: { [out, into] in out.press(); into.press() },
            files: { [out, into] in
                // 윈도우에서 끌고 온 파일은 받아 둔 경로가 끌기에 실려 있어도 맥의 파일로 치지 않는다
                guard !into.carrying, let u = out.files(), let m = sender.offer(u) else { return nil }
                Log.write("파일", "맥에서 \(u.count)개 끌고 감")
                return m
            },
            letGo: { [into] in
                guard into.letGo() else { return false }
                Log.write("파일", "윈도우에서 끌고 온 것을 내려놓고 넘어감")
                return true
            },
            carryOut: { [out] in out.cancel(at: CGEvent(source: nil)?.location ?? .zero) },
            carryEnd: { [out] in out.finish() },
            carryIn: { [into] id, items, p in DispatchQueue.main.async { into.begin(id, items, at: p ?? CGEvent(source: nil)?.location ?? .zero) } },
            swallow: { [into] t, e in into.swallow(t, e) })
        DispatchQueue.global(qos: .utility).async { Drops.prune() }
        receiver.onChange = { [card, into] s in DispatchQueue.main.async { card.show(s); into.progressed() } }
        card.onCancel = { receiver.cancel() }
    }

    func setConnected(_ on: Bool) { if !on { sender.stop(); receiver.lost() } }
    /// 앱이 꺼지기 직전에.
    func forget() { into.forget() }
}
