import AppKit

/// 메뉴 막대 아이콘과 메뉴.
final class MenuController: NSObject, NSMenuDelegate {
    private let link: Link
    private let capture: Capture
    private let monitors: Monitors
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let status = NSMenuItem(title: "윈도우 찾는 중", action: nil, keyEquivalent: "")
    private let notice = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let permission = NSMenuItem(title: "손쉬운 사용 권한 켜기…", action: nil, keyEquivalent: "")
    private let switchItem = NSMenuItem(title: "윈도우로 넘기기", action: nil, keyEquivalent: "w")
    private let edgeMenu = NSMenu()
    private let autostart = NSMenuItem(title: "로그인할 때 자동 실행", action: nil, keyEquivalent: "")
    private static let edges: [(Edge, String)] = [(.off, "끔"), (.left, "왼쪽"), (.right, "오른쪽"), (.top, "위"), (.bottom, "아래")]
    private var remote = false
    private var place = Place(edge: .right)
    private let arrange: ArrangeWindow
    private let icon = StatusIcon()
    private var asking = false
    private var noticeTimer: Timer?

    init(link: Link, capture: Capture, monitors: Monitors) {
        self.link = link; self.capture = capture; self.monitors = monitors
        arrange = ArrangeWindow(board: monitors.big)
        super.init()
        let m = NSMenu()
        m.autoenablesItems = false
        status.isEnabled = false; notice.isEnabled = false; notice.isHidden = true
        m.addItem(status); m.addItem(notice)
        permission.target = self; permission.action = #selector(openPermission); permission.isHidden = true
        m.addItem(permission)
        let board = NSMenuItem(); board.view = monitors.view
        m.addItem(board)
        m.addItem(entry("모니터 배치…", #selector(openArrange)))
        m.addItem(.separator())
        switchItem.target = self; switchItem.action = #selector(toggle); switchItem.keyEquivalentModifierMask = [.control, .option]
        m.addItem(switchItem)
        for (i, e) in Self.edges.enumerated() {
            let it = entry(e.1, #selector(pickEdge)); it.tag = i; edgeMenu.addItem(it)
        }
        let edgeItem = NSMenuItem(title: "화면 끝으로 넘기기", action: nil, keyEquivalent: ""); edgeItem.submenu = edgeMenu
        m.addItem(edgeItem)
        let saved = UserDefaults.standard
        // 손으로 놓은 자리가 있으면 그 자리, 없으면 고른 쪽에 맞춰 붙인다(0.6까지의 '밀어 놓은 거리'는 쓰지 않는다)
        let spot = saved.object(forKey: "spotZoom") == nil ? nil : Spot(x: saved.double(forKey: "spotX"), y: saved.double(forKey: "spotY"), zoom: saved.double(forKey: "spotZoom"))
        monitors.onHint = { [arrange] in arrange.setHint($0) }
        apply(Place(edge: Edge(rawValue: saved.string(forKey: "edge") ?? "") ?? .right, spot: spot))
        monitors.view.onPlace = { [weak self] in self?.choose($0) }
        monitors.big.onPlace = { [weak self] in self?.choose($0) }
        arrange.onReset = { [weak self] in if let s = self { s.choose(Place(edge: s.place.edge == .off ? .right : s.place.edge)) } }
        m.addItem(.separator())
        m.addItem(entry("새 기기 연결…", #selector(pair)))
        autostart.target = self; autostart.action = #selector(toggleAutostart)
        m.addItem(autostart)
        m.addItem(entry("기록 폴더 열기", #selector(openLogs)))
        m.addItem(.separator())
        m.addItem(entry("종료", #selector(quit)))
        m.delegate = self
        item.menu = m
        setState(.searching)
    }

    private func entry(_ title: String, _ action: Selector) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: ""); i.target = self; return i
    }

    func setState(_ s: LinkState) {
        var connected = false
        switch s {
        case .searching: status.title = link.needsPairing ? "아래 ‘새 기기 연결…’을 눌러 윈도우와 연결하세요" : "윈도우 찾는 중"
        case .connected: status.title = "윈도우 연결됨"; connected = true; setNotice(nil)
        case .disconnected(let r): status.title = "끊김: \(r)"
        case .failed(let r): status.title = "시작 실패: \(r)"
        }
        item.button?.appearsDisabled = !connected
        item.button?.toolTip = "이음 · \(status.title)"
        drawIcon()
    }

    func setRemote(_ on: Bool) {
        remote = on; drawIcon()
        switchItem.title = on ? "맥으로 돌아오기" : "윈도우로 넘기기"
    }

    func setPermission(_ ok: Bool) {
        permission.isHidden = ok
        switchItem.isEnabled = ok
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
        for (i, x) in Self.edges.enumerated() { edgeMenu.items[i].state = x.0 == p.edge ? .on : .off }
        capture.setPlace(p)
        monitors.setPlace(p)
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
        notice.title = text ?? ""; notice.isHidden = text == nil
    }

    private func drawIcon() {
        if let b = item.button { icon.show(remote ? "desktopcomputer" : "arrow.left.arrow.right", on: b) }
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
        setNotice("새 기기 기다리는 중 (60초)")
        noticeTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: false) { [weak self] _ in self?.setNotice(nil) }
    }
    // 시스템 설정에서 바꿨을 수도 있으니 메뉴를 열 때마다 다시 본다
    func menuWillOpen(_ menu: NSMenu) { autostart.state = Autostart.isOn ? .on : .off }
    @objc private func toggleAutostart() {
        let on = !Autostart.isOn
        do { try Autostart.set(on); Log.write("자동 실행", on ? "켬" : "끔") }
        catch {
            Log.write("자동 실행", "바꾸지 못함(\(error.localizedDescription))")
            setNotice("자동 실행을 바꾸지 못했어요. 시스템 설정의 로그인 항목을 확인해 주세요")
            noticeTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: false) { [weak self] _ in self?.setNotice(nil) }
        }
    }
    @objc private func openLogs() { NSWorkspace.shared.open(App.logDir) }
    @objc private func quit() { NSApp.terminate(nil) }
}
