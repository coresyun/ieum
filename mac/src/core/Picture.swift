import Foundation
import Compression

/// 클립보드 사진을 주고받는 꼴. 너비·높이(각 4바이트) 뒤에, 위에서 아래로 한 점에 4바이트(파랑·초록·빨강·안 씀)씩 늘어놓은 것을 눌러 담는다.
/// 한 번에 보내기에는 커서 조각(clipPart)으로 나눈다. C#의 Picture와 같은 값이 나와야 한다.
enum Picture {
    static let maxPixels = 40_000_000, maxBytes = 64 << 20, chunk = 262_144
    static let first: UInt8 = 1, last: UInt8 = 2

    /// 너무 크면 nil.
    static func pack(width: Int, height: Int, bgra: Data) -> [Msg]? {
        guard width > 0, height > 0, width * height <= maxPixels, bgra.count == width * height * 4,
              let z = try? (bgra as NSData).compressed(using: .zlib) as Data, z.count + 8 <= maxBytes else { return nil }
        var all = Data()
        for v in [UInt32(width), UInt32(height)] { withUnsafeBytes(of: v.littleEndian) { all.append(contentsOf: $0) } }
        all.append(z)
        var out: [Msg] = []
        var at = 0
        while at < all.count {
            let end = min(at + chunk, all.count)
            out.append(.clipPart(flags: (at == 0 ? first : 0) | (end == all.count ? last : 0), all.subdata(in: at..<end)))
            at = end
        }
        return out
    }

    /// 눌린 것을 푼다. 푼 크기가 정확히 n바이트가 아니면(더 크게 풀리는 것도) nil. n보다 많이 풀지 않는다.
    static func inflate(_ d: Data, exactly n: Int) -> Data? {
        guard n > 0, !d.isEmpty else { return nil }
        var out = Data(count: n + 1)
        let got = out.withUnsafeMutableBytes { o in
            d.withUnsafeBytes { i in
                compression_decode_buffer(o.bindMemory(to: UInt8.self).baseAddress!, n + 1, i.bindMemory(to: UInt8.self).baseAddress!, d.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard got == n else { return nil }
        out.removeLast()
        return out
    }

    /// 조각을 모은다. 다 모이면 사진을 돌려준다.
    struct Joiner {
        private var buf: Data?
        mutating func add(flags: UInt8, _ d: Data) -> (width: Int, height: Int, bgra: Data)? {
            if flags & first != 0 { buf = Data() }
            guard var b = buf, b.count + d.count <= maxBytes else { buf = nil; return nil }
            b.append(d); buf = b
            guard flags & last != 0 else { return nil }
            buf = nil
            guard b.count > 8 else { return nil }
            // 상대가 보낸 값이라 그대로 믿지 않는다: 곱하기 전에 한 변씩 한도를 보고, 풀 때도 그 크기까지만 푼다
            let w = Int(b.le32(0)), h = Int(b.le32(4))
            guard w > 0, h > 0, w <= maxPixels, h <= maxPixels / w, let raw = Picture.inflate(b.subdata(in: 8..<b.count), exactly: w * h * 4) else { return nil }
            return (w, h, raw)
        }
    }
}

private extension Data {
    func le32(_ i: Int) -> UInt32 { (0..<4).reduce(UInt32(0)) { $0 | UInt32(self[startIndex + i + $1]) << (8 * UInt32($1)) } }
}
