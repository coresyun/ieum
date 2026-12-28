import AppKit

/// 메뉴 막대 아이콘과 메뉴.
final class MenuController: NSObject {
    private let link: Link
    private let capture: Capture
    private let monitors: Monitors
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let panel: PanelWindow
    private var statusText = "윈도우 찾는 중", notice: String?
    private var linked = false, allowed = true
    private static let edges: [(Edge, String)] = [(.off, "끔"), (.left, "왼쪽"), (.right, "오른쪽"), (.top, "위"), (.bottom, "아래")]
    private var remote = false
    private var place = Place(edge: .right)
    private let arrange: ArrangeWindow
    private var calibrate: Calibrate!
    private let icon = StatusIcon()
    private var asking = false
    private var noticeTimer: Timer?

    init(link: Link, capture: Capture, monitors: Monitors) {
        self.link = link; self.capture = capture; self.monitors = monitors
        arrange = ArrangeWindow(board: monitors.big)
        panel = PanelWindow(board: monitors.view)
        super.init()
        item.button?.target = self; item.button?.action = #selector(clicked)
        panel.view.onAct = { [weak self] in self?.act($0) }
        let saved = UserDefaults.standard
        // 손으로 놓은 자리가 있으면 그 자리, 없으면 고른 쪽에 맞춰 붙인다(0.6까지의 '밀어 놓은 거리'는 쓰지 않는다)
        let spot = saved.object(forKey: "spotZoom") == nil ? nil : Spot(x: saved.double(forKey: "spotX"), y: saved.double(forKey: "spotY"), zoom: saved.double(forKey: "spotZoom"))
        monitors.onHint = { [arrange] in arrange.setHint($0) }
        apply(Place(edge: Edge(rawValue: saved.string(forKey: "edge") ?? "") ?? .right, spot: spot))
        monitors.view.onPlace = { [weak self] in self?.choose($0) }
        monitors.big.onPlace = { [weak self] in self?.choose($0) }
        calibrate = Calibrate(capture: capture, apply: { [weak self] in self?.choose($0) }, say: { [weak self] in self?.setNotice($0) })
        arrange.onFit = { [weak self] in self?.calibrate.start() }
        arrange.onReset = { [weak self] in if let s = self { s.choose(Place(edge: s.place.edge == .off ? .right : s.place.edge)) } }
        setState(.searching)
    }

    private func entry(_ title: String, _ action: Selector) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: ""); i.target = self; return i
    }

    func setState(_ s: LinkState) {
        linked = false
        switch s {
        case .searching: statusText = link.needsPairing ? "아직 연결한 윈도우가 없어요" : "윈도우 찾는 중"
        case .connected: statusText = "윈도우 연결됨"; linked = true; setNotice(nil)
        case .disconnected(let r): statusText = "끊김: \(r)"
        case .failed(let r): statusText = "시작 실패: \(r)"
        }
        item.button?.toolTip = "이음 · \(statusText)"
        drawIcon(); refresh()
    }

    func setRemote(_ on: Bool) { remote = on; drawIcon(); refresh() }

    func setPermission(_ ok: Bool) { allowed = ok; refresh() }

    /// 지금 상태를 화면에 옮긴다.
    private func refresh() {
        var m = PanelView.Model()
        m.linked = linked; m.stateText = statusText; m.notice = notice
        m.title = !linked ? "윈도우를 찾는 중" : !allowed ? "입력 권한이 필요해요" : remote ? "윈도우에서 입력 중" : "맥에서 입력 중"
        m.primary = !linked ? .pair : !allowed ? .permission : remote ? .toMac : .toWindows
        m.edge = Self.edges.first { $0.0 == place.edge }?.1 ?? "끔"
        m.edgeOn = place.edge != .off
        m.turn = [Edge.right: 0, .bottom: 1, .left: 2, .top: 3][place.edge] ?? 0
        m.autostart = Autostart.isOn
        panel.view.model = m
    }

    @objc private func clicked() { if panel.shown { panel.hide() } else if let b = item.button { refresh(); panel.show(under: b) } }

    private func act(_ p: PanelView.Part) {
        switch p {
        case .primary:
            if !linked { pair() } else if !allowed { panel.hide(); openPermission() } else { panel.hide(); toggle() }
        case .arrange: panel.hide(); openArrange()
        case .autostart: toggleAutostart(); refresh()
        case .edge:
            let m = NSMenu()
            for (i, e) in Self.edges.enumerated() { let it = entry(e.1, #selector(pickEdge)); it.tag = i; it.state = e.0 == place.edge ? .on : .off; m.addItem(it) }
            m.popUp(positioning: nil, at: panel.view.anchor(.edge), in: panel.view)
        case .more:
            let m = NSMenu()
            if linked { m.addItem(entry("새 기기 연결…", #selector(pair))) }
            if let a = Self.address() { m.addItem(entry("이 맥의 주소  \(a)", #selector(copyAddress))) }
            m.addItem(entry("기록 폴더 열기", #selector(openLogs)))
            m.addItem(.separator())
            m.addItem(entry("이음 끄기", #selector(quit)))
            m.popUp(positioning: nil, at: panel.view.anchor(.more), in: panel.view)
        }
    }

    func blocked(_ b: Blocked) {
        switch b {
        case .secureInput:
            setNotice("맥이 비밀번호 입력 중이라 넘어갈 수 없어요")
            noticeTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: false) { [weak self] _ in self?.setNotice(nil) }
        case .notConnected: break
        }
        // 아이콘을 두 번 깜빡여 알린다
        for i in 0..<4 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12 * Double(i)) { [weak self] in self?.item.button?.alphaValue = i % 2 == 0 ? 0.15 : 1 }
        }
    }

    private func apply(_ p: Place) {
        place = p
        capture.setPlace(p)
        monitors.setPlace(p)
        refresh()
    }

    private func choose(_ p: Place) {
        apply(p)
        UserDefaults.standard.set(p.edge.rawValue, forKey: "edge")
        for (k, v) in [("spotX", p.spot?.x), ("spotY", p.spot?.y), ("spotZoom", p.spot?.zoom)] {
            if let v { UserDefaults.standard.set(v, forKey: k) } else { UserDefaults.standard.removeObject(forKey: k) }
        }
    }

    func setNotice(_ text: String?) {
        noticeTimer?.invalidate(); noticeTimer = nil
        notice = text; refresh()
    }

    private func drawIcon() {
        if let b = item.button { icon.show(remote ? "desktopcomputer" : "arrow.left.arrow.right", on: b); icon.dim(!linked) }
    }

    // MARK: 새 기기 숫자 확인

    func askCode(_ code: String, _ reply: @escaping (Bool) -> Void) {
        setNotice(nil)
        // 메인 큐 안에서 창을 띄우면 다른 알림이 막히므로 런루프에서 따로 띄운다
        RunLoop.main.perform { [self] in
            asking = true
            let a = NSAlert()
            a.messageText = "윈도우에 같은 숫자가 보이나요?"
            a.informativeText = "\(code.prefix(3)) \(code.suffix(3))"
            a.addButton(withTitle: "맞음"); a.addButton(withTitle: "아님")
            NSApp.activate()
            let r = a.runModal()
            asking = false
            if r == .alertFirstButtonReturn { reply(true) } else if r == .alertSecondButtonReturn { reply(false) }
        }
    }

    func closeCode() { if asking { NSApp.abortModal() } }

    @objc private func toggle() { capture.toggle() }
    // 끄면 놓아 둔 자리는 그대로 두고, 쪽을 고르면 그쪽 모니터에 맞춰 다시 붙인다
    @objc private func pickEdge(_ sender: NSMenuItem) { let e = Self.edges[sender.tag].0; choose(Place(edge: e, spot: e == .off ? place.spot : nil)) }
    @objc private func openArrange() { arrange.show() }
    @objc private func openPermission() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
    @objc private func pair() {
        link.openPairing()
        setNotice("새 기기 기다리는 중 (60초)" + (Self.address().map { "\n윈도우가 맥을 못 찾으면 윈도우 이음에서 ‘맥 주소로 직접 연결’을 누르고 \($0) 을 넣으세요." } ?? ""))
        noticeTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: false) { [weak self] _ in self?.setNotice(nil) }
    }

    /// 이 맥이 공유기에서 받은 주소. 윈도우가 다른 공유기 대역에 있어 맥을 못 찾을 때 윈도우에 직접 넣는다.
    /// 밖으로 나가는 길에 쓰는 주소를 고른다(주소만 묻고 아무것도 보내지 않는다).
    static func address() -> String? {
        let s = socket(AF_INET, SOCK_DGRAM, 0)
        guard s >= 0 else { return nil }
        defer { close(s) }
        var to = sockaddr_in()
        to.sin_len = UInt8(MemoryLayout<sockaddr_in>.size); to.sin_family = sa_family_t(AF_INET); to.sin_port = UInt16(9).bigEndian; to.sin_addr.s_addr = inet_addr("192.0.2.1")
        let size = socklen_t(MemoryLayout<sockaddr_in>.size)
        guard withUnsafePointer(to: &to, { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(s, $0, size) } }) == 0 else { return nil }
        var me = sockaddr_in(), len = size
        guard withUnsafeMutablePointer(to: &me, { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(s, $0, &len) } }) == 0 else { return nil }
        return String(cString: inet_ntoa(me.sin_addr))
    }

    @objc private func copyAddress() {
        guard let a = Self.address() else { return }
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(a, forType: .string)
        setNotice("주소 \(a) 을 복사했어요. 윈도우 이음의 ‘맥 주소로 직접 연결’에 넣으세요.")
        noticeTimer?.invalidate()
        noticeTimer = Timer.scheduledTimer(withTimeInterval: 8, repeats: false) { [weak self] _ in self?.setNotice(nil) }
    }
    @objc private func toggleAutostart() {
        let on = !Autostart.isOn
        do { try Autostart.set(on); Log.write("자동 실행", on ? "켬" : "끔") }
        catch {
            Log.write("자동 실행", "바꾸지 못함(\(error.localizedDescription))")
            setNotice("자동 실행을 바꾸지 못했어요. 시스템 설정의 로그인 항목을 확인해 주세요")
            noticeTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: false) { [weak self] _ in self?.setNotice(nil) }
        }
    }
    @objc private func openLogs() { panel.hide(); NSWorkspace.shared.open(App.logDir) }
    @objc private func quit() { NSApp.terminate(nil) }
}
