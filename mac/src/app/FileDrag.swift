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

/// 맥에서 끌고 있는 파일을 알아내고, 윈도우로 넘어가면 맥 쪽 끌기를 취소한다.
final class DragOut {
    private let q = DispatchQueue(label: "ieum.drag", qos: .userInteractive)
    private let board = NSPasteboard(name: .drag)
    private var before = -1, used = true
    private var pad: Pad?                           // 메인에서만 쓴다

    /// 왼쪽 버튼을 누른 순간. 그 뒤에 번호가 바뀌면 새로 끌기 시작한 것이다.
    func press() { q.async { [self] in before = board.changeCount; used = false } }

    func files() -> [URL]? {
        q.sync {
            guard !used, board.changeCount != before,
                  let u = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !u.isEmpty else { return nil }
            used = true                             // 한 번 누른 동안에는 한 번만 넘긴다
            return u
        }
    }

    /// 아무것도 받지 않는 창을 마우스 아래에 깔고 거기서 놓은 것으로 만든다. 파일은 제자리에 남는다.
    /// 창은 finish()까지 둔다: 맥의 끌기가 혹시 안 끝났더라도 엉뚱한 곳에 놓이지 않게.
    func cancel(at p: CGPoint) {
        DispatchQueue.main.async { [self] in
            pad?.orderOut(nil)
            let new = Pad(at: p, view: NSView())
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

/// 윈도우에서 끌고 온 파일을 맥에서 이어서 끈다. 놓으면 그 자리에 받는다.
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
    private let lock = NSLock()
    private var held = false                        // 지금 맥에서 윈도우 파일을 끌고 있다(lock 안에서)

    /// 입력을 가로채는 스레드에서 부른다. 윈도우 파일을 끌고 있었으면 true(이어서 맥의 끌기를 없던 일로 끝내야 한다).
    func letGo() -> Bool { lock.withLock { let h = held; held = false; return h } }

    init(receiver: FileReceiver, cancelled: @escaping (UInt32) -> Void) { self.receiver = receiver; self.cancelled = cancelled }

    /// 메인에서 부른다. p는 마우스가 돌아온 자리(CG 좌표).
    func begin(_ id: UInt32, _ items: [DragItem], at p: CGPoint) {
        close()
        self.id = id; self.items = items
        let grip = Grip(), pad = Pad(at: p, view: grip, wide: true)
        self.pad = pad
        grip.onDown = { [weak self, weak grip] e in if let self, let grip { self.start(e, grip) } }
        pad.orderFrontRegardless()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) { [weak self] in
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
        pressed = nil
        let at = view.convert(e.locationInWindow, from: nil)
        let drags = items.enumerated().map { i, item in
            let type = item.dir ? UTType.folder : UTType(filenameExtension: (item.name as NSString).pathExtension) ?? .data
            let promise = NSFilePromiseProvider(fileType: type.identifier, delegate: self)
            promise.userInfo = Ticket(id: id, item: i, count: items.count, name: item.name)
            let d = NSDraggingItem(pasteboardWriter: promise)
            d.setDraggingFrame(NSRect(x: at.x - 40, y: at.y - 8, width: 48, height: 48), contents: NSWorkspace.shared.icon(for: type))
            return d
        }
        let s = view.beginDraggingSession(with: drags, event: e, source: self)
        s.draggingFormation = .pile
        s.animatesToStartingPositionsOnCancelOrFail = false
        pad?.ignoresMouseEvents = true              // 이음 창 위에 놓이지 않게
        lock.withLock { held = true }
        Log.write("파일", "윈도우에서 \(items.count)개 끌고 옴")
    }

    private func giveUp(_ why: String) {
        Log.write("파일", "끌기를 잇지 못함(\(why))")
        if let p = pressed { pressed = nil; Synthetic.mouse(.leftMouseUp, p) }      // 가짜 누름은 짝을 맞춰 뗀다
        cancelled(id); close()
    }
    private func close() { pad?.orderOut(nil); pad = nil }

    func draggingSession(_ s: NSDraggingSession, sourceOperationMaskFor c: NSDraggingContext) -> NSDragOperation { .copy }
    func draggingSession(_ s: NSDraggingSession, endedAt p: NSPoint, operation: NSDragOperation) {
        lock.withLock { held = false }
        if operation == [] { cancelled(id) }
        close()
    }

    private struct Ticket { let id: UInt32, item: Int, count: Int, name: String }
    func filePromiseProvider(_ p: NSFilePromiseProvider, fileNameForType t: String) -> String {
        // 맥 파일 이름에는 /를 쓸 수 없고, 놓은 폴더 밖을 가리키는 이름(..)도 받지 않는다
        FileName.top((p.userInfo as? Ticket)?.name ?? "파일")
    }
    func operationQueue(for p: NSFilePromiseProvider) -> OperationQueue { writes }
    func filePromiseProvider(_ p: NSFilePromiseProvider, writePromiseTo url: URL, completionHandler done: @escaping (Error?) -> Void) {
        guard let t = p.userInfo as? Ticket else { return done(CocoaError(.fileWriteUnknown)) }
        receiver.get(t.id, item: t.item, of: t.count, to: FileName.free(url)) { why in done(why.map { _ in CocoaError(.userCancelled) }) }
    }
}

/// 파일 끌기에 관한 것을 한데 잇는다.
final class Files {
    private let sender: FileSender, receiver: FileReceiver
    private let out = DragOut(), into: DragIn, card = Card()

    init(link: Link, capture: Capture) {
        let sender = FileSender { link.send($0) }, receiver = FileReceiver { link.send($0) }
        self.sender = sender; self.receiver = receiver
        into = DragIn(receiver: receiver) { link.send(.dragCancel($0)) }
        link.onFile = { m in
            sender.receive(m); receiver.receive(m)
            switch m {
            case .canFiles: link.send(.canFiles); DispatchQueue.main.async { capture.receive(m) }      // 연결됐다는 소식 뒤에 닿게
            case .dragOffer, .dragCancel: capture.receive(m)
            default: break
            }
        }
        capture.setDrag(press: { [out] in out.press() },
            files: { [out] in
                guard let u = out.files(), let m = sender.offer(u) else { return nil }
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
            carryIn: { [into] id, items, p in DispatchQueue.main.async { into.begin(id, items, at: p ?? CGEvent(source: nil)?.location ?? .zero) } })
        receiver.onChange = { [card] s in DispatchQueue.main.async { card.show(s) } }
        card.onCancel = { receiver.cancel() }
    }

    func setConnected(_ on: Bool) { if !on { sender.stop(); receiver.lost() } }
}
