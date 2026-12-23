import AppKit

/// 메뉴 막대 아이콘. 바뀔 때 맥 기본 '아이콘 바꾸기' 효과(content transition)로 이어진다.
final class StatusIcon {
    private(set) var name = ""
    private(set) var changing: NSImageView?        // 바뀌는 동안만 단추 위에 얹는 그림

    func show(_ next: String, on button: NSStatusBarButton) {
        guard next != name, let new = NSImage(systemSymbolName: next, accessibilityDescription: "이음") else { return }
        new.isTemplate = true
        let old = name.isEmpty ? nil : button.image
        name = next
        guard let old, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { button.image = new; return }
        let v = changing ?? NSImageView(frame: button.bounds.offsetBy(dx: 0, dy: button.isFlipped ? 0.5 : -0.5))
        if changing == nil {
            v.symbolConfiguration = .init(pointSize: 13, weight: .medium)       // 단추가 그리는 크기·굵기와 같게(재서 맞춤)
            v.autoresizingMask = [.width, .height]
            v.image = old
            v.alphaValue = button.appearsDisabled ? 0.35 : 1
            button.addSubview(v)
            button.contentTintColor = .clear        // 원래 그림은 자리를 지키도록 두고 보이지만 않게 한다
            changing = v
        }
        v.setSymbolImage(new, contentTransition: .replace)      // 도중에 또 바뀌면 그 자리에서 이어서 바꾼다
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self, weak button] in
            guard let self, self.name == next, self.changing === v else { return }
            button?.image = new
            button?.contentTintColor = nil
            v.removeFromSuperview()
            self.changing = nil
        }
    }
}
