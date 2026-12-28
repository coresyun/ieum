import AppKit

/// 메뉴 막대 아이콘을 누르면 열리는 화면. 지금 어디에 입력되는지, 넘기는 단추, 자주 쓰는 설정을 한 장에 둔다.
final class PanelView: NSView {
    enum Part: Hashable { case more, primary, edge, arrange, autostart }
    enum Primary { case toWindows, toMac, pair, permission }
    struct Model {
        var linked = false, stateText = "윈도우 찾는 중", title = "윈도우를 찾는 중", notice: String?
        var primary = Primary.pair, edge = "오른쪽", turn = 0, edgeOn = true, autostart = false
    }

    static let width: CGFloat = 336
    private static let pad: CGFloat = 14
    var model = Model() { didSet { arrange() } }
    var onAct: ((Part) -> Void)?
    /// 높이가 바뀌면 창이 따라 맞춘다.
    var onHeight: ((CGFloat) -> Void)?
    private let board: BoardView
    private var spots: [Part: NSRect] = [:]
    private var noticeTop: CGFloat = 0, lineY: CGFloat = 0
    private var hover: Part?, pressed: Part?

    init(board: BoardView) {
        self.board = board
        super.init(frame: NSRect(x: 0, y: 0, width: Self.width, height: 400))
        wantsLayer = true
        layer?.cornerRadius = Corner.panel; layer?.cornerCurve = .continuous; layer?.masksToBounds = true
        addSubview(board)
        board.onResize = { [weak self] in self?.arrange() }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        arrange()
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func viewDidChangeEffectiveAppearance() { needsDisplay = true; board.needsDisplay = true }

    private func noticeText(_ t: Tone) -> NSAttributedString? {
        guard let n = model.notice else { return nil }
        let p = NSMutableParagraphStyle(); p.lineBreakMode = .byWordWrapping
        return NSAttributedString(string: n, attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: t.muted, .paragraphStyle: p])
    }

    /// 위에서부터 차례로 자리를 잡는다.
    func arrange() {
        let p = Self.pad, w = Self.width - p * 2
        var y: CGFloat = 16 + 20 + 3 + 32
        spots[.more] = NSRect(x: Self.width - p - 30, y: 15, width: 30, height: 30)
        noticeTop = y + 2
        if let n = noticeText(Tone(self)) { y += 6 + ceil(n.boundingRect(with: NSSize(width: w - 4, height: 400), options: [.usesLineFragmentOrigin]).height) }
        y += 13
        board.setFrameOrigin(NSPoint(x: p, y: y))
        if board.frame.width != w { board.setFrameSize(NSSize(width: w, height: board.frame.height)) }
        y += board.frame.height + 10
        spots[.primary] = NSRect(x: p, y: y, width: w, height: 44); y += 44 + 8
        spots[.edge] = NSRect(x: p - 8, y: y, width: w + 16, height: 40); y += 40
        spots[.arrange] = NSRect(x: p - 8, y: y, width: w + 16, height: 40); y += 40 + 4
        lineY = y; y += 5
        spots[.autostart] = NSRect(x: p - 8, y: y, width: w + 16, height: 40); y += 40 + 6
        if frame.height != y { setFrameSize(NSSize(width: Self.width, height: y)); onHeight?(y) }
        needsDisplay = true
    }

    // MARK: 누르기

    private func part(at e: NSEvent) -> Part? {
        let p = convert(e.locationInWindow, from: nil)
        return spots.first { $0.value.contains(p) }?.key
    }
    override func mouseMoved(with e: NSEvent) { let h = part(at: e); if h != hover { hover = h; needsDisplay = true } }
    override func mouseExited(with e: NSEvent) { if hover != nil { hover = nil; needsDisplay = true } }
    override func mouseDown(with e: NSEvent) { pressed = part(at: e); needsDisplay = true }
    override func mouseUp(with e: NSEvent) {
        let was = pressed; pressed = nil; needsDisplay = true
        if let was, part(at: e) == was { onAct?(was) }
    }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    /// 고르는 메뉴를 띄울 자리(그 줄의 오른쪽 아래).
    func anchor(_ p: Part) -> NSPoint { let r = spots[p] ?? .zero; return NSPoint(x: r.maxX - 150, y: r.maxY + 2) }

    // MARK: 그리기

    private func write(_ s: String, _ size: CGFloat, _ weight: NSFont.Weight, _ color: NSColor, x: CGFloat, midY: CGFloat, right: Bool = false, kern: CGFloat = -0.3) -> CGFloat {
        let f = NSFont.systemFont(ofSize: size, weight: weight)
        let t = NSAttributedString(string: s, attributes: [.font: f, .foregroundColor: color, .kern: kern])
        let w = ceil(t.size().width)
        // 글자의 실제 높이(대문자 키) 가운데를 맞춘다
        t.draw(at: NSPoint(x: right ? x - w : x, y: midY + f.capHeight / 2 - f.ascender))
        return w
    }

    private func put(_ name: String, _ size: CGFloat, _ weight: NSFont.Weight, _ color: NSColor, midX: CGFloat, midY: CGFloat, turn: Int = 0) {
        guard let i = symbol(name, size, weight, color) else { return }
        let s = i.size
        NSGraphicsContext.saveGraphicsState()
        let t = NSAffineTransform(); t.translateX(by: midX, yBy: midY); t.rotate(byDegrees: CGFloat(turn) * 90); t.concat()
        i.draw(in: NSRect(x: -s.width / 2, y: -s.height / 2, width: s.width, height: s.height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        NSGraphicsContext.restoreGraphicsState()
    }

    override func draw(_ dirty: NSRect) {
        let t = Tone(self), p = Self.pad
        t.pop.setFill(); bounds.fill()
        defer {     // 가장자리의 가는 선: 바탕과 창이 또렷이 나뉜다
            let line = Corner.path(bounds.insetBy(dx: 0.25, dy: 0.25), Corner.panel); line.lineWidth = 0.5; t.edge.setStroke(); line.stroke()
        }

        // 연결 상태(작게)와 지금 입력되는 곳(크게)
        (model.linked ? t.green : t.sub).setFill()
        NSBezierPath(ovalIn: NSRect(x: p + 2, y: 16 + 6, width: 8, height: 8)).fill()
        _ = write(model.stateText, 13.5, .medium, t.muted, x: p + 2 + 14, midY: 16 + 10)
        _ = write(model.title, 22, .bold, t.text, x: p + 2, midY: 16 + 20 + 3 + 16, kern: -0.8)
        if let n = noticeText(t) { n.draw(with: NSRect(x: p + 2, y: noticeTop, width: Self.width - p * 2 - 4, height: 400), options: [.usesLineFragmentOrigin]) }
        if let r = spots[.more] {
            (hover == .more || pressed == .more ? t.hair : t.fill).setFill(); NSBezierPath(ovalIn: r).fill()
            put("ellipsis", 15, .semibold, hover == .more ? t.blue : t.muted, midX: r.midX, midY: r.midY)
        }

        // 넘기는 단추
        if let r = spots[.primary] {
            Tone.solid.setFill(); Corner.path(r, Corner.block).fill()
            if pressed == .primary { NSColor.black.withAlphaComponent(0.12).setFill(); Corner.path(r, Corner.block).fill() }
            let name: String
            switch model.primary {
            case .toWindows: name = "윈도우로 넘기기"
            case .toMac: name = "맥으로 돌아오기"
            case .pair: name = "새 기기 연결"
            case .permission: name = "손쉬운 사용 권한 켜기"
            }
            _ = write(name, 15, .semibold, .white, x: r.minX + 14, midY: r.midY)
            if model.primary == .toWindows || model.primary == .toMac {
                for (i, k) in ["control", "option", "W"].enumerated() {
                    let c = NSRect(x: r.maxX - 11 - 22 * 3 - 3 * 2 + CGFloat(i) * 25, y: r.midY - 11, width: 22, height: 22)
                    let b = Corner.path(c.insetBy(dx: 0.5, dy: 0.5), Corner.chip)
                    NSColor.white.withAlphaComponent(0.15).setFill(); b.fill()
                    NSColor.white.withAlphaComponent(0.25).setStroke(); b.lineWidth = 1; b.stroke()
                    if k == "W" { let w = NSAttributedString(string: k, attributes: [.font: NSFont.systemFont(ofSize: 12.5, weight: .semibold)]).size().width
                        _ = write(k, 12.5, .semibold, .white, x: c.midX - w / 2, midY: c.midY, kern: 0) }
                    else { put(k, 11, .semibold, .white, midX: c.midX, midY: c.midY) }
                }
            } else { put("chevron.right", 13, .semibold, .white, midX: r.maxX - 18, midY: r.midY) }
        }

        // 자주 쓰는 설정
        func row(_ part: Part, _ icon: String, _ title: String, turn: Int = 0, dim: Bool = false) -> NSRect {
            let r = spots[part] ?? .zero
            if hover == part || pressed == part { t.fill.setFill(); Corner.path(r, Corner.block).fill() }
            put(icon, 15, .medium, dim ? t.sub : t.muted, midX: r.minX + 10 + 11, midY: r.midY, turn: turn)
            _ = write(title, 14, .medium, t.text, x: r.minX + 10 + 22 + 9, midY: r.midY)
            return r
        }
        var r = row(.edge, "rectangle.righthalf.inset.filled.arrow.right", "화면 끝으로 넘기기", turn: model.turn, dim: !model.edgeOn)
        put("chevron.down", 11, .semibold, t.sub, midX: r.maxX - 9 - 7, midY: r.midY + 1)
        _ = write(model.edge, 13.5, .medium, model.edgeOn ? t.blue : t.sub, x: r.maxX - 9 - 14 - 7, midY: r.midY, right: true)
        r = row(.arrange, "display.2", "모니터 배치")
        put("chevron.right", 12, .semibold, t.sub, midX: r.maxX - 9 - 6, midY: r.midY)
        t.hair.setFill(); NSRect(x: p + 2, y: lineY, width: Self.width - p * 2 - 4, height: 1).fill()
        r = row(.autostart, "power", "로그인할 때 자동 실행")
        let sw = NSRect(x: r.maxX - 9 - 39, y: r.midY - 12, width: 39, height: 24)
        (model.autostart ? Tone.solid : t.off).setFill(); NSBezierPath(roundedRect: sw, xRadius: 12, yRadius: 12).fill()
        let knob = NSRect(x: model.autostart ? sw.maxX - 22 : sw.minX + 2, y: sw.minY + 2, width: 20, height: 20)
        NSGraphicsContext.saveGraphicsState()
        let sh = NSShadow(); sh.shadowBlurRadius = 3; sh.shadowOffset = NSSize(width: 0, height: -1); sh.shadowColor = NSColor.black.withAlphaComponent(0.18); sh.set()
        NSColor.white.setFill(); NSBezierPath(ovalIn: knob).fill()
        NSGraphicsContext.restoreGraphicsState()
    }
}

/// 화면을 담는 창. 메뉴 막대 아이콘 아래에 뜨고, 바깥을 누르면 닫힌다.
final class PanelWindow: NSPanel {
    let view: PanelView
    private var watch: Any?

    init(board: BoardView) {
        view = PanelView(board: board)
        super.init(contentRect: view.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isOpaque = false; backgroundColor = .clear; hasShadow = true
        level = .popUpMenu; collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isReleasedWhenClosed = false; hidesOnDeactivate = false
        contentView = view
        view.onHeight = { [weak self] h in
            guard let self else { return }
            let f = self.frame
            self.setFrame(NSRect(x: f.minX, y: f.maxY - h, width: PanelView.width, height: h), display: true)     // 위쪽 끝은 그대로
        }
    }
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { hide() }

    var shown: Bool { isVisible }

    func show(under button: NSView) {
        view.arrange()
        guard let w = button.window else { return }
        let b = w.frame, screen = (w.screen ?? NSScreen.main)?.visibleFrame ?? b, h = view.frame.height
        let x = min(max(b.midX - PanelView.width / 2, screen.minX + 8), screen.maxX - PanelView.width - 8)
        setFrame(NSRect(x: x, y: b.minY - 6 - h, width: PanelView.width, height: h), display: true)
        invalidateShadow()
        orderFrontRegardless(); makeKey()
        if watch == nil {
            watch = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in self?.hide() }
        }
    }

    func hide() {
        if let m = watch { NSEvent.removeMonitor(m); watch = nil }
        orderOut(nil)
    }
}
