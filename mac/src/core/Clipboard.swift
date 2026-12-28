import AppKit

/// 맥 클립보드. 메인 스레드에서만 부른다.
final class Clipboard {
    private let pb: NSPasteboard
    private let send: (String) -> Void
    private var policy = ClipPolicy()
    private var seen = -1                 // 마지막으로 본 클립보드 번호
    /// 상대가 사진을 주고받을 수 있는지.
    var imagesOK = false
    private let sendPart: (Msg) -> Void
    private var joiner = Picture.Joiner()
    private let work = DispatchQueue(label: "ieum.clip.picture", qos: .utility)

    init(pasteboard: NSPasteboard = .general, send: @escaping (String) -> Void, sendPart: @escaping (Msg) -> Void = { _ in }) { pb = pasteboard; self.send = send; self.sendPart = sendPart }

    /// 윈도우로 넘어갈 때 부른다. 그사이 새로 복사한 글자만 보낸다.
    func sendIfChanged() {
        guard pb.changeCount != seen else { return }
        seen = pb.changeCount
        let types = pb.types ?? []
        // 비밀번호 관리 앱이 "남기지 말라"고 표시한 것은 읽지도 않는다
        let concealed = types.contains { ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType"].contains($0.rawValue) }
        guard types.contains(.string) else { if imagesOK, !concealed { sendPicture() }; return }
        guard !concealed, var t = pb.string(forType: .string) else { return }
        t = t.replacingOccurrences(of: "\r\n", with: "\n")
        if t.unicodeScalars.contains(where: { (0x1100...0x11FF).contains($0.value) }) { t = t.precomposedStringWithCanonicalMapping }
        if t.utf8.count > Wire.maxClip { Log.write("복사", "1MB가 넘어 보내지 않음") }
        if policy.shouldSend(text: t, concealed: false) { send(t) }
    }

    /// 캡처한 사진처럼 글자 없이 그림만 복사한 것을 보낸다. 크기를 줄이는 일은 뒤에서 한다.
    private func sendPicture() {
        guard let d = pb.data(forType: .png) ?? pb.data(forType: .tiff), let src = CGImageSourceCreateWithData(d as CFData, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return }
        let w = img.width, h = img.height
        guard w > 0, h > 0, w * h <= Picture.maxPixels else { return Log.write("복사", "사진이 너무 커서 보내지 않음(\(w)×\(h))") }
        policy.forget()
        work.async { [sendPart] in
            guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue), let p = ctx.data else { return }
            ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))      // 비치는 곳은 흰색으로
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
            guard let parts = Picture.pack(width: w, height: h, bgra: Data(bytes: p, count: w * h * 4)) else { return Log.write("복사", "사진이 너무 커서 보내지 않음(\(w)×\(h))") }
            parts.forEach(sendPart)
            Log.write("복사", "사진 보냄(\(w)×\(h), 조각 \(parts.count))")
        }
    }

    /// 윈도우에서 온 사진 조각. 다 모이면 클립보드에 넣는다.
    func receive(part flags: UInt8, _ d: Data) {
        guard let pic = joiner.add(flags: flags, d) else { return }
        work.async { [weak self] in
            guard let provider = CGDataProvider(data: pic.bgra as CFData),
                  let img = CGImage(width: pic.width, height: pic.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: pic.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                                    provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { return }
            let rep = NSBitmapImageRep(cgImage: img)
            guard let png = rep.representation(using: .png, properties: [:]) else { return }
            let tiff = rep.tiffRepresentation
            DispatchQueue.main.async {
                guard let self else { return }
                self.policy.forget()
                self.pb.clearContents()
                self.pb.setData(png, forType: .png)
                if let tiff { self.pb.setData(tiff, forType: .tiff) }
                self.seen = self.pb.changeCount
                Log.write("복사", "사진 받음(\(pic.width)×\(pic.height))")
            }
        }
    }

    func receive(_ text: String) {
        policy.didReceive(text: text)
        pb.clearContents()
        pb.setString(text, forType: .string)
        seen = pb.changeCount
    }
}
