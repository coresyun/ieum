import AppKit

/// 받는 동안 시계 옆에 뜨는 알림. 1초 안에 끝나면 뜨지 않는다.
final class Card {
    var onCancel: (() -> Void)?
    private var panel: NSPanel?, view = CardView(), started: Date?, state = CopyState(), hide: DispatchWorkItem?

    init() { view.onClose = { [weak self] in guard let self else { return }; if self.state.phase == .busy { self.onCancel?() }; self.dismiss() } }

    func show(_ s: CopyState) {
        let was = state.phase
        state = s
        switch s.phase {
        case .busy:
            if was != .busy {
                hide?.cancel(); if panel != nil { dismiss() }
                let t = Date(); started = t
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                    if let self, self.started == t, self.state.phase == .busy { self.present() }
                }
            }
            if panel != nil { view.state = s }
        case .done: started = nil; if panel != nil { view.state = s; dismiss(after: 3) }
        case .failed: started = nil; present(); dismiss(after: 8)
        case .cancelled, .idle: started = nil; dismiss()
        }
    }

    private func present() {
        view.state = state
        guard panel == nil else { return }
        // 마우스가 있는 모니터의 메뉴 막대 아래 오른쪽
        let at = NSEvent.mouseLocation, screen = NSScreen.screens.first { $0.frame.contains(at) } ?? NSScreen.main
        guard let area = screen?.visibleFrame else { return }
        let size = CardView.size, p = NSPanel(contentRect: NSRect(x: area.maxX - size.width - 12, y: area.maxY - size.height - 12, width: size.width, height: size.height),
                                              styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isReleasedWhenClosed = false; p.level = .statusBar; p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = true; p.hidesOnDeactivate = false
        p.contentView = view
        p.alphaValue = 0
        p.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.2; p.animator().alphaValue = 1 }
        panel = p
    }

    private func dismiss(after t: Double) {
        hide?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.dismiss() }
        hide = w
        DispatchQueue.main.asyncAfter(deadline: .now() + t, execute: w)
    }

    private func dismiss() {
        hide?.cancel(); hide = nil
        guard let p = panel else { return }
        panel = nil
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.2; p.animator().alphaValue = 0 }) { p.orderOut(nil) }
    }
}

final class CardView: NSView {
    static let size = NSSize(width: 348, height: 92)
    var state = CopyState() { didSet { needsDisplay = true } }
    var onClose: (() -> Void)?
    private static let blue = NSColor(srgbRed: 0, green: 0x71 / 255, blue: 0xE3 / 255, alpha: 1)
    private var close: NSRect { NSRect(x: 307.5, y: 10.5, width: 32, height: 32) }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseUp(with e: NSEvent) { if state.phase != .done, close.contains(convert(e.locationInWindow, from: nil)) { onClose?() } }
    init() { super.init(frame: NSRect(origin: .zero, size: Self.size)) }
    required init?(coder: NSCoder) { nil }

    /// 전체 크기에 맞는 단위 하나로 둘 다 적는다.
    static func sizes(_ s: CopyState) -> String {
        let t = Double(s.total), (unit, name) = t >= 1e9 ? (1e9, "GB") : t >= 1e6 ? (1e6, "MB") : (1e3, "KB")
        func n(_ v: UInt64) -> String { let x = Double(v) / unit; return unit == 1e9 ? String(format: "%.1f", x) : String(Int(x.rounded(.up))) }
        return "\(n(s.total))\(name) 중 \(n(min(s.done, s.total)))\(name)"
    }

    override func draw(_ r: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 16, yRadius: 16).fill()
        let title: String, sub: String, icon: String, tint: NSColor
        switch state.phase {
        case .failed(let why): (title, sub, icon, tint) = ("복사를 멈췄어요", why.text, "exclamationmark.circle.fill", .labelColor)
        case .done: (title, sub, icon, tint) = ("복사했어요", "파일 \(state.files)개", "checkmark.circle.fill", Self.blue)
        default:
            (title, sub, icon, tint) = (state.files > 0 ? "파일 \(state.files)개 복사하는 중" : "복사하는 중", state.total > 0 ? Self.sizes(state) : "준비하고 있어요", "doc.text.fill", Self.blue)
        }
        symbol(icon, 32, tint, at: NSPoint(x: 37, y: 46))
        let busy = state.phase == .busy, top: CGFloat = busy ? 19 : 26
        text(title, 15, .bold, .labelColor, top)
        text(sub, 13, .medium, .secondaryLabelColor, top + 21)
        if busy {
            let track = NSRect(x: 66, y: 68, width: 237, height: 5), part = state.total > 0 ? CGFloat(min(1, Double(state.done) / Double(state.total))) : 0
            NSColor.quaternaryLabelColor.setFill(); NSBezierPath(roundedRect: track, xRadius: 2.5, yRadius: 2.5).fill()
            if part > 0 { Self.blue.setFill(); NSBezierPath(roundedRect: NSRect(x: 66, y: 68, width: max(5, 237 * part), height: 5), xRadius: 2.5, yRadius: 2.5).fill() }
        }
        if state.phase != .done { symbol("xmark", 12, .secondaryLabelColor, at: NSPoint(x: close.midX, y: close.midY)) }
    }

    private func text(_ s: String, _ size: CGFloat, _ w: NSFont.Weight, _ c: NSColor, _ y: CGFloat) {
        (s as NSString).draw(at: NSPoint(x: 66, y: y), withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: w), .foregroundColor: c])
    }
    private func symbol(_ name: String, _ size: CGFloat, _ c: NSColor, at p: NSPoint) {
        let k = NSImage.SymbolConfiguration(pointSize: size, weight: .medium).applying(.init(paletteColors: name.hasSuffix("circle.fill") ? [.windowBackgroundColor, c] : [c]))
        guard let i = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(k) else { return }
        i.draw(in: NSRect(x: p.x - i.size.width / 2, y: p.y - i.size.height / 2, width: i.size.width, height: i.size.height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
}
