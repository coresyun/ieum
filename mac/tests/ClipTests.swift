import AppKit

func clipTests() {
    var p = ClipPolicy()
    check(!p.shouldSend(text: nil, concealed: false), "nil")
    check(!p.shouldSend(text: "", concealed: false), "empty")
    check(p.shouldSend(text: String(repeating: "a", count: 1_048_576), concealed: false), "max size")
    check(!p.shouldSend(text: String(repeating: "a", count: 1_048_577), concealed: false), "over max")
    check(!p.shouldSend(text: String(repeating: "가", count: 349_526), concealed: false), "bytes, not letters")
    check(!p.shouldSend(text: "비밀", concealed: true) && p.shouldSend(text: "비밀", concealed: false), "concealed is not remembered")
    check(p.shouldSend(text: "가", concealed: false) && !p.shouldSend(text: "가", concealed: false), "same twice")
    p.didReceive(text: "나")
    check(!p.shouldSend(text: "나", concealed: false), "no echo")
    check(p.shouldSend(text: "가", concealed: false), "old text again after receiving another")

    let pb = NSPasteboard.withUniqueName(); defer { pb.releaseGlobally() }
    var sent: [String] = []
    let c = Clipboard(pasteboard: pb) { sent.append($0) }
    func copy(_ s: String, _ extra: String? = nil) {
        pb.clearContents(); pb.setString(s, forType: .string)
        if let extra { pb.setString("", forType: .init(extra)) }
    }
    c.sendIfChanged(); check(sent.isEmpty, "nothing copied yet")
    copy("안녕\r\n하세요 😀"); c.sendIfChanged(); c.sendIfChanged()
    check(sent == ["안녕\n하세요 😀"], "sent once, newlines unified: \(sent)")
    copy("한글".decomposedStringWithCanonicalMapping); c.sendIfChanged()
    check(sent.last.map { Array($0.unicodeScalars).count } == 2, "split hangul is joined")
    copy("암호1", "org.nspasteboard.ConcealedType"); c.sendIfChanged()
    copy("암호2", "org.nspasteboard.TransientType"); c.sendIfChanged()
    check(sent.count == 2, "password manager content stays on mac")
    c.receive("윈도우에서")
    check(pb.string(forType: .string) == "윈도우에서", "received text is on the clipboard")
    c.sendIfChanged(); check(sent.count == 2, "received text is not sent back")
    pb.clearContents(); pb.setData(Data([1, 2, 3]), forType: .png); c.sendIfChanged()
    check(sent.count == 2, "pictures are left alone")
}
