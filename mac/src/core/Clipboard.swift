import AppKit

/// 맥 클립보드. 메인 스레드에서만 부른다.
final class Clipboard {
    private let pb: NSPasteboard
    private let send: (String) -> Void
    private var policy = ClipPolicy()
    private var seen = -1                 // 마지막으로 본 클립보드 번호

    init(pasteboard: NSPasteboard = .general, send: @escaping (String) -> Void) { pb = pasteboard; self.send = send }

    /// 윈도우로 넘어갈 때 부른다. 그사이 새로 복사한 글자만 보낸다.
    func sendIfChanged() {
        guard pb.changeCount != seen else { return }
        seen = pb.changeCount
        let types = pb.types ?? []
        guard types.contains(.string) else { return }
        // 비밀번호 관리 앱이 "남기지 말라"고 표시한 것은 읽지도 않는다
        let concealed = types.contains { ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType"].contains($0.rawValue) }
        guard !concealed, var t = pb.string(forType: .string) else { return }
        t = t.replacingOccurrences(of: "\r\n", with: "\n")
        if t.unicodeScalars.contains(where: { (0x1100...0x11FF).contains($0.value) }) { t = t.precomposedStringWithCanonicalMapping }
        if t.utf8.count > Wire.maxClip { Log.write("복사", "1MB가 넘어 보내지 않음") }
        if policy.shouldSend(text: t, concealed: false) { send(t) }
    }

    func receive(_ text: String) {
        policy.didReceive(text: text)
        pb.clearContents()
        pb.setString(text, forType: .string)
        seen = pb.changeCount
    }
}
