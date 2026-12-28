import AppKit

/// 메뉴 막대 아이콘. 바뀔 때 앞 기호가 줄어들며 사라지고 새 기호가 그 자리에서 커지며 나타난다.
/// 기호마다 크기가 달라 단추에 바로 넣으면 바뀔 때마다 자리가 조금씩 움직인다. 그래서 단추에는 크기가 늘 같은 빈 그림을 넣고,
/// 기호 둘을 같은 가운데에 겹쳐 두고 가운데를 기준으로만 줄이고 키운다. (맥 기본 '아이콘 바꾸기' 효과는 기호를 위아래로 옮겨서 쓰지 않는다.)
final class StatusIcon {
    private(set) var name = ""
    private var box: NSView?
    private var views: [NSImageView] = []      // [지금 보이는 것, 쉬는 것]

    func show(_ next: String, on button: NSStatusBarButton) {
        guard next != name, let new = NSImage(systemSymbolName: next, accessibilityDescription: "이음") else { return }
        new.isTemplate = true
        let first = name.isEmpty
        name = next
        if box == nil {
            let blank = NSImage(size: NSSize(width: 22, height: 18)); blank.isTemplate = true
            button.image = blank
            let b = NSView(frame: button.bounds); b.autoresizingMask = [.width, .height]; b.wantsLayer = true
            for _ in 0..<2 {
                let v = NSImageView(frame: b.bounds)
                v.symbolConfiguration = .init(pointSize: 13, weight: .medium)
                v.autoresizingMask = [.width, .height]
                v.imageScaling = .scaleNone; v.imageAlignment = .alignCenter
                v.wantsLayer = true
                b.addSubview(v); views.append(v)
            }
            button.addSubview(b); box = b
        }
        let old = views[0], now = views[1]
        views = [now, old]
        now.image = new
        for v in [old, now] { v.layer?.removeAllAnimations() }
        old.layer?.opacity = 0; now.layer?.opacity = 1
        now.layer?.transform = CATransform3DIdentity; old.layer?.transform = CATransform3DIdentity
        guard !first, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }

        // 가운데를 기준으로 k배
        func scaled(_ v: NSView, _ k: CGFloat) -> CATransform3D {
            let c = CGPoint(x: v.bounds.midX, y: v.bounds.midY)
            return CATransform3DTranslate(CATransform3DScale(CATransform3DMakeTranslation(c.x, c.y, 0), k, k, 1), -c.x, -c.y, 0)
        }
        func run(_ v: NSView, _ key: String, from: Any, to: Any, delay: Double, time: Double, curve: CAMediaTimingFunction) {
            let a = CABasicAnimation(keyPath: key)
            a.fromValue = from; a.toValue = to; a.duration = time; a.timingFunction = curve
            a.beginTime = CACurrentMediaTime() + delay; a.fillMode = .backwards
            v.layer?.add(a, forKey: key)
        }
        let out = CAMediaTimingFunction(name: .easeIn), back = CAMediaTimingFunction(controlPoints: 0.3, 1.5, 0.5, 1)      // 살짝 넘쳤다 돌아온다
        run(old, "opacity", from: 1, to: 0, delay: 0, time: 0.14, curve: out)
        run(old, "transform", from: CATransform3DIdentity, to: scaled(old, 0.5), delay: 0, time: 0.14, curve: out)
        run(now, "opacity", from: 0, to: 1, delay: 0.09, time: 0.14, curve: CAMediaTimingFunction(name: .easeOut))
        run(now, "transform", from: scaled(now, 0.5), to: CATransform3DIdentity, delay: 0.09, time: 0.3, curve: back)
    }

    /// 연결이 없을 때는 흐리게.
    func dim(_ on: Bool) { box?.alphaValue = on ? 0.35 : 1 }
}
