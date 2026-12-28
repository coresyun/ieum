import AppKit
import CoreText

/// 높이 맞추기: 맥 화면 끝에 표시를 띄우고, 윈도우 화면에서 같은 높이에 포인터를 두고 누른 자리 두 곳으로 윈도우 상자의 위치와 크기를 계산한다.
final class Calibrate {
    private let capture: Capture
    private let apply: (Place) -> Void
    private let say: (String?) -> Void
    private var panel: NSPanel?
    private var job: (side: Edge, screen: CGRect, guest: CGSize, at: [Double], got: [(at: Double, f: Double)])?

    init(capture: Capture, apply: @escaping (Place) -> Void, say: @escaping (String?) -> Void) { self.capture = capture; self.apply = apply; self.say = say }

    func start() {
        guard job == nil else { return }
        capture.layout { [weak self] info in
            guard let self else { return }
            // 윈도우와 가장 길게 맞닿은 모니터의 변에서 맞춘다
            guard let info, let e = Layout.side(info.frame, info.screens),
                  let r = Layout.touching(info.frame, info.screens).filter({ $0.side == e }).map(\.screen).max(by: { Calibrate.shared($0, info.frame, e) < Calibrate.shared($1, info.frame, e) })
            else { return self.say("윈도우가 연결된 뒤에 맞출 수 있어요") }
            let side = e == .left || e == .right, lo = side ? r.minY : r.minX, len = side ? r.height : r.width
            self.job = (e, r, info.guest, [lo + len * 0.25, lo + len * 0.75], [])
            self.step(info.frame)
        }
    }

    private static func shared(_ r: CGRect, _ g: CGRect, _ e: Edge) -> Double {
        e == .left || e == .right ? min(g.maxY, r.maxY) - max(g.minY, r.minY) : min(g.maxX, r.maxX) - max(g.minX, r.minX)
    }

    /// 다음 표시를 띄우고, 윈도우에서 누르기를 기다린다.
    private func step(_ g: CGRect) {
        guard let j = job else { return }
        let at = j.at[j.got.count], side = j.side == .left || j.side == .right
        show(at, "윈도우 화면에서 이 선과 같은 \(side ? "높이" : "자리")에 포인터를 두고 클릭하세요", "\(j.got.count + 1)/2 · Esc 그만두기")
        // 지금 배치대로라면 들어갈 자리에서 시작한다
        let start = side ? g.minY : g.minX, len = side ? g.height : g.width
        capture.mark(j.side, at: min(max((at - start) / max(len, 1), 0.02), 0.98)) { [weak self] f in
            guard let self, var j = self.job else { return }
            guard let f else { return self.end(nil, "높이 맞추기를 그만뒀어요") }
            j.got.append((at, f)); self.job = j
            if j.got.count < 2 { return self.step(g) }
            guard let spot = Layout.fit(j.side, screen: j.screen, marks: j.got, guest: j.guest) else { return self.end(nil, "두 자리가 맞지 않아요. 다시 해 주세요") }
            self.apply(Place(edge: j.side, spot: spot))
            self.end(EdgeGeometry.point(on: j.screen, edge: j.side, fraction: 0.75), "높이를 맞췄어요")
        }
    }

    private func end(_ p: CGPoint?, _ text: String) {
        job = nil
        panel?.orderOut(nil); panel = nil
        capture.endMark(at: p)
        say(text)
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in if self?.job == nil { self?.say(nil) } }
    }

    private func show(_ at: Double, _ text: String, _ sub: String) {
        guard let j = job else { return }
        let v = MarkView(side: j.side, text: text, sub: sub)
        let top = NSScreen.screens.first?.frame.maxY ?? 0, r = j.screen, s = v.frame.size
        let origin: NSPoint
        switch j.side {         // 선의 끝이 화면 끝에 닿게 놓는다(AppKit 좌표는 아래가 0)
        case .right: origin = NSPoint(x: r.maxX - s.width, y: top - at - s.height / 2)
        case .left: origin = NSPoint(x: r.minX, y: top - at - s.height / 2)
        case .top: origin = NSPoint(x: at - s.width / 2, y: top - r.minY - s.height)
        default: origin = NSPoint(x: at - s.width / 2, y: top - r.maxY)
        }
        let p = panel ?? {
            let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = false; p.level = .statusBar; p.ignoresMouseEvents = true
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            return p
        }()
        p.contentView = v
        p.setFrame(NSRect(origin: origin, size: s), display: true)
        p.orderFrontRegardless()
        panel = p
    }
}

/// 연속 곡선 모서리 상자(모서리가 원호보다 일찍 휘기 시작해 부드럽게 이어진다).
enum Squircle {
    static func path(_ r: NSRect, radius: Double) -> NSBezierPath {
        let k = min(radius * 1.28, min(r.width, r.height) / 2), p = NSBezierPath(), n = 12
        // 모서리마다 초타원(지수 5) 곡선을 점으로 잇는다
        func corner(_ cx: Double, _ cy: Double, _ from: Double) {
            for i in 0...n {
                let t = from + Double(i) / Double(n) * .pi / 2, c = cos(t), s = sin(t)
                let x = cx + k * (c < 0 ? -1 : 1) * pow(abs(c), 0.4), y = cy + k * (s < 0 ? -1 : 1) * pow(abs(s), 0.4)
                if p.isEmpty { p.move(to: NSPoint(x: x, y: y)) } else { p.line(to: NSPoint(x: x, y: y)) }
            }
        }
        corner(r.maxX - k, r.maxY - k, 0); corner(r.minX + k, r.maxY - k, .pi / 2)
        corner(r.minX + k, r.minY + k, .pi); corner(r.maxX - k, r.minY + k, .pi * 1.5)
        p.close()
        return p
    }
}

/// 화면 끝까지 닿는 선과 안내 글. 선이 맞출 자리다.
final class MarkView: NSView {
    private let side: Edge, text: String, sub: String
    private static let blue = NSColor(srgbRed: 0, green: 0x71 / 255, blue: 0xE3 / 255, alpha: 1)

    init(side: Edge, text: String, sub: String) {
        self.side = side; self.text = text; self.sub = sub
        let wide = side == .left || side == .right
        super.init(frame: NSRect(x: 0, y: 0, width: wide ? 460 : 420, height: wide ? 164 : 204))
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirty: NSRect) {
        let b = bounds, wide = side == .left || side == .right
        // 안내 상자: 선에서 조금 떨어뜨려, 화면 끝 반대쪽에 둔다
        let box: NSRect
        switch side {
        case .right: box = NSRect(x: 0, y: b.midY + 14, width: 420, height: 60)
        case .left: box = NSRect(x: b.width - 420, y: b.midY + 14, width: 420, height: 60)
        case .top: box = NSRect(x: 0, y: 0, width: 420, height: 60)
        default: box = NSRect(x: 0, y: b.height - 60, width: 420, height: 60)
        }
        NSColor(white: 0.11, alpha: 0.96).setFill()
        Squircle.path(box, radius: 14).fill()
        Self.line(text, .systemFont(ofSize: 14, weight: .semibold), .white, in: NSRect(x: box.minX + 18, y: box.midY, width: box.width - 36, height: box.height / 2 - 6))
        Self.line(sub, .systemFont(ofSize: 12, weight: .regular), NSColor(white: 1, alpha: 0.62), in: NSRect(x: box.minX + 18, y: box.minY + 6, width: box.width - 36, height: box.height / 2 - 6))
        // 맞출 선: 화면 끝에 닿고, 끝에 작은 세모
        Self.blue.setFill(); Self.blue.setStroke()
        let l = NSBezierPath(); l.lineWidth = 3; l.lineCapStyle = .round
        let tip: NSPoint, tail: NSPoint
        switch side {
        case .right: tip = NSPoint(x: b.maxX, y: b.midY); tail = NSPoint(x: b.maxX - 300, y: b.midY)
        case .left: tip = NSPoint(x: 0, y: b.midY); tail = NSPoint(x: 300, y: b.midY)
        case .top: tip = NSPoint(x: b.midX, y: b.maxY); tail = NSPoint(x: b.midX, y: b.maxY - 130)
        default: tip = NSPoint(x: b.midX, y: 0); tail = NSPoint(x: b.midX, y: 130)
        }
        l.move(to: tail); l.line(to: tip); l.stroke()
        let dx = (tip.x - tail.x).sign == .minus ? -1.0 : 1.0, dy = (tip.y - tail.y).sign == .minus ? -1.0 : 1.0
        let head = NSBezierPath()
        head.move(to: tip)
        if wide { head.line(to: NSPoint(x: tip.x - dx * 14, y: tip.y + 9)); head.line(to: NSPoint(x: tip.x - dx * 14, y: tip.y - 9)) }
        else { head.line(to: NSPoint(x: tip.x + 9, y: tip.y - dy * 14)); head.line(to: NSPoint(x: tip.x - 9, y: tip.y - dy * 14)) }
        head.close(); head.fill()
    }

    /// 글자를 실제 그려지는 모양 기준으로 칸의 세로 가운데에 놓는다(왼쪽 맞춤).
    private static func line(_ s: String, _ font: NSFont, _ color: NSColor, in r: NSRect) {
        let a = NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color])
        let l = CTLineCreateWithAttributedString(a)
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.textPosition = .zero            // 잉크 상자는 지금 글자 자리를 기준으로 나오므로 먼저 0으로 돌린다
        let ink = CTLineGetImageBounds(l, ctx)
        ctx.textPosition = CGPoint(x: r.minX - ink.minX, y: r.midY - ink.midY)
        CTLineDraw(l, ctx)
    }
}
