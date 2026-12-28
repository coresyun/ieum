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
    check(sent.count == 2, "a broken picture is left alone")

    // 사진: 상대가 받을 수 있다고 알린 뒤에만 보내고, 받은 쪽 클립보드에 같은 그림이 들어간다
    func wait(_ ok: () -> Bool) { let end = Date().addingTimeInterval(5); while !ok(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) } }
    // 왼쪽 위는 파랑, 오른쪽 아래는 노랑인 그림
    let make = CGContext(data: nil, width: 300, height: 200, bitsPerComponent: 8, bytesPerRow: 1200, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    make.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)); make.fill(CGRect(x: 0, y: 100, width: 150, height: 100))
    make.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 0, alpha: 1)); make.fill(CGRect(x: 150, y: 0, width: 150, height: 100))
    let rep = NSBitmapImageRep(cgImage: make.makeImage()!)
    let png = rep.representation(using: .png, properties: [:])!
    let lock = NSLock(); var parts: [Msg] = []
    let from = NSPasteboard.withUniqueName(); defer { from.releaseGlobally() }
    let a = Clipboard(pasteboard: from, send: { _ in }, sendPart: { m in lock.withLock { parts.append(m) } })
    from.clearContents(); from.setData(png, forType: .png)
    a.sendIfChanged(); RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    check(lock.withLock { parts.isEmpty }, "pictures are not sent to an app that cannot take them")
    a.imagesOK = true; from.clearContents(); from.setData(png, forType: .png); a.sendIfChanged()
    wait { lock.withLock { if case .clipPart(let f, _)? = parts.last { return f & Picture.last != 0 }; return false } }
    let to = NSPasteboard.withUniqueName(); defer { to.releaseGlobally() }
    let b = Clipboard(pasteboard: to, send: { _ in }, sendPart: { m in lock.withLock { parts.append(m) } })
    b.imagesOK = true
    let n = lock.withLock { parts.count }
    for p in lock.withLock({ parts }) { if case .clipPart(let f, let d) = p { b.receive(part: f, d) } }
    wait { to.data(forType: .png) != nil }
    // 받은 그림을 sRGB 그대로 펼쳐서 점의 색(빨강·초록·파랑)을 읽는다
    let back = to.data(forType: .png).flatMap { CGImageSourceCreateWithData($0 as CFData, nil) }.flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
    let read = CGContext(data: nil, width: 300, height: 200, bitsPerComponent: 8, bytesPerRow: 1200, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    if let back { read.draw(back, in: CGRect(x: 0, y: 0, width: 300, height: 200)) }
    let bytes = read.data!.assumingMemoryBound(to: UInt8.self)
    func at(_ x: Int, _ y: Int) -> [UInt8] { let i = (y * 300 + x) * 4; return [bytes[i], bytes[i + 1], bytes[i + 2]] }
    check(n > 0 && back?.width == 300 && back?.height == 200, "picture arrives on the other clipboard \(n) \(back?.width ?? 0)×\(back?.height ?? 0)")
    check(at(30, 20) == [0, 0, 255] && at(270, 180) == [255, 255, 0] && at(270, 20) == [255, 255, 255],
          "its colours and direction are kept exactly, clear parts turn white \(at(30, 20)) \(at(270, 180)) \(at(270, 20))")
    check(to.data(forType: .tiff) != nil, "it is also there as tiff")
    b.sendIfChanged(); RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    check(lock.withLock { parts.count } == n, "a received picture is not sent back")
}
