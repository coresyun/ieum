import AppKit

/// ‘모니터 배치’ 창: 윈도우 모니터를 크게 보면서 끌어 옮기고 크기를 맞춘다.
final class ArrangeWindow: NSObject {
    /// ‘처음으로’를 누름.
    var onReset: (() -> Void)?
    /// ‘높이 맞추기’를 누름.
    var onFit: (() -> Void)?
    private let window: NSWindow
    private let board: BoardView
    private let hint = NSTextField(wrappingLabelWithString: "")
    private var placed = false

    init(board: BoardView) {
        self.board = board
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 680, height: 500), styleMask: [.titled, .closable], backing: .buffered, defer: true)
        super.init()
        window.title = "모니터 배치"
        window.isReleasedWhenClosed = false
        let v = window.contentView!
        board.frame = NSRect(x: 6, y: 96, width: 668, height: 398)
        v.addSubview(board)
        let how = NSTextField(wrappingLabelWithString: "윈도우 상자를 끌어 옮기고, 오른쪽 아래 모서리를 끌어 크기를 맞추세요. 방향키로 한 칸씩, Shift와 함께 누르면 열 칸씩 움직여요.")
        for (t, y, c) in [(hint, 52.0, NSColor.labelColor), (how, 16.0, NSColor.secondaryLabelColor)] {
            t.font = .systemFont(ofSize: 13); t.textColor = c
            t.frame = NSRect(x: 20, y: y, width: 440, height: 34)
            v.addSubview(t)
        }
        let done = NSButton(title: "완료", target: self, action: #selector(close)), reset = NSButton(title: "처음으로", target: self, action: #selector(resetPlace))
        done.keyEquivalent = "\r"
        done.frame = NSRect(x: 584, y: 16, width: 80, height: 32); reset.frame = NSRect(x: 478, y: 16, width: 98, height: 32)
        let fit = NSButton(title: "높이 맞추기", target: self, action: #selector(fitPlace))
        fit.frame = NSRect(x: 478, y: 54, width: 186, height: 32)        // 두 번 클릭으로 높이와 크기를 맞춘다
        v.addSubview(done); v.addSubview(reset); v.addSubview(fit)
    }

    func setHint(_ s: String) { hint.stringValue = s }

    func show() {
        if !placed { window.center(); placed = true }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(board)
    }

    @objc private func close() { window.close() }
    @objc private func resetPlace() { onReset?() }
    @objc private func fitPlace() { window.close(); onFit?() }
}
