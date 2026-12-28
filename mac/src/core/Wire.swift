import Foundation

enum Wire {
    static let version: UInt8 = 1
    static let maxFrame = 1_048_640
    static let maxClip = 1_048_576
    static let maxName = 255
    /// 파일은 이만큼씩 잘라 보내고, 받았다는 답 없이 `fileWindow`까지만 앞서 보낸다(마우스가 밀리지 않게).
    static let fileChunk = 65_536, fileWindow = 524_288, maxPath = 4_096
}

enum WireError: Error { case empty, unknownType(UInt8), truncated, tooLong, badText }

/// 끌고 있는 파일이나 폴더 하나.
struct DragItem: Equatable { var name: String, dir: Bool }

/// 두 컴퓨터가 주고받는 메시지. 첫 바이트가 종류, 나머지는 리틀 엔디언.
enum Msg: Equatable {
    case ping(UInt32), pong(UInt32), auth(Data), pairOk(name: String)
    case screenInfo(width: Int32, height: Int32)
    case enter(x: UInt16, y: UInt16), leave, mouseMove(x: UInt16, y: UInt16)
    case button(UInt8, down: Bool), wheel(dy: Int16, dx: Int16), key(usage: UInt16, down: Bool)
    case releaseAll, clipText(String), bye(UInt8)
    case displays(Displays)
    /// 상대 컴퓨터를 가운데에서 옆으로 밀어 놓은 거리(보내는 쪽 좌표). 0이면 가운데.
    case shift(Int32)
    /// 파일을 주고받을 수 있는 앱임.
    case canFiles
    /// 이 파일들을 끌고 넘어간다. 내용은 놓은 뒤에 보낸다. id는 보내는 쪽이 정한다.
    case dragOffer(id: UInt32, items: [DragItem])
    /// 윈도우에서 버튼을 누른 채 화면 끝에 닿음. 파일을 끌고 있으면 dragOffer로 답한다.
    case dragProbe
    case dragCancel(UInt32)
    /// 놓았으니 이 항목을 보내 달라.
    case fileGet(id: UInt32, item: UInt16)
    case fileTotal(id: UInt32, files: UInt32, bytes: UInt64)
    /// 파일이나 폴더 하나의 시작. path는 끌던 항목 안에서의 자리(그 항목 자신이면 빈 글자), time은 고친 때(1970년부터 밀리초).
    case fileItem(id: UInt32, item: UInt16, dir: Bool, size: UInt64, time: Int64, path: String)
    case fileData(id: UInt32, Data)
    case fileDone(id: UInt32, item: UInt16, ok: Bool)
    /// 지금까지 저장한 바이트.
    case fileAck(id: UInt32, UInt64)
    /// 윈도우 화면 전체를 놓은 자리와 크기(맥 좌표). canPlace를 보낸 상대에게만 보낸다.
    case place(x: Int32, y: Int32, w: Int32, h: Int32)
    /// place를 알아듣는 앱임.
    case canPlace
    /// 클립보드 사진을 주고받을 수 있다(1.2.1부터). 이 소식을 보낸 상대에게만 clipPart를 보낸다.
    case canImage
    /// 클립보드 사진의 조각(Picture 참고).
    case clipPart(flags: UInt8, Data)
    /// 더 새로운 앱이 보낸, 몰라도 되는 소식. 연결을 끊지 않고 넘긴다.
    case later(UInt8)

    var isFile: Bool {
        switch self {
        case .canFiles, .dragOffer, .dragProbe, .dragCancel, .fileGet, .fileTotal, .fileItem, .fileData, .fileDone, .fileAck: return true
        default: return false
        }
    }

    func encode() -> Data {
        switch self {
        case .ping(let s): return Data([0x01]) + le(s)
        case .pong(let s): return Data([0x02]) + le(s)
        case .auth(let sig): return Data([0x03]) + sig
        case .pairOk(let name): return Data([0x04]) + Data(name.utf8)
        case .screenInfo(let w, let h): return Data([0x10]) + le(w) + le(h)
        case .enter(let x, let y): return Data([0x11]) + le(x) + le(y)
        case .leave: return Data([0x12])
        case .mouseMove(let x, let y): return Data([0x13]) + le(x) + le(y)
        case .button(let b, let down): return Data([0x14, b, down ? 1 : 0])
        case .wheel(let dy, let dx): return Data([0x15]) + le(dy) + le(dx)
        case .key(let u, let down): return Data([0x16]) + le(u) + Data([down ? 1 : 0])
        case .releaseAll: return Data([0x17])
        case .clipText(let t): return Data([0x20]) + Data(t.utf8)
        case .bye(let r): return Data([0x30, r])
        case .displays(let d):
            var o = Data([0x40, d.edge, d.active]) + le(d.scale) + Data([UInt8(min(d.list.count, Displays.maxCount))])
            for m in d.list.prefix(Displays.maxCount) {
                var name = m.name
                while name.utf8.count > Displays.maxName { name.removeLast() }
                o += le(m.x) + le(m.y) + le(m.w) + le(m.h) + Data([UInt8(name.utf8.count)]) + Data(name.utf8)
            }
            return o
        case .shift(let v): return Data([0x41]) + le(v)
        case .canFiles: return Data([0x42, 1])
        case .dragOffer(let id, let items):
            var o = Data([0x43]) + le(id) + le(UInt16(items.count))
            for i in items { let n = Data(i.name.utf8); o += [i.dir ? 1 : 0]; o += le(UInt16(n.count)); o += n }
            return o
        case .dragProbe: return Data([0x44])
        case .dragCancel(let id): return Data([0x45]) + le(id)
        case .fileGet(let id, let i): return Data([0x46]) + le(id) + le(i)
        case .fileTotal(let id, let n, let b): return Data([0x47]) + le(id) + le(n) + le(b)
        case .fileItem(let id, let i, let dir, let size, let time, let path):
            var o = Data([0x48]) + le(id) + le(i)
            o += [dir ? 1 : 0]; o += le(size); o += le(time); o += Data(path.utf8)
            return o
        case .fileData(let id, let d): return Data([0x49]) + le(id) + d
        case .fileDone(let id, let i, let ok): return Data([0x4A]) + le(id) + le(i) + Data([ok ? 0 : 1])
        case .fileAck(let id, let n): return Data([0x4B]) + le(id) + le(n)
        case .place(let x, let y, let w, let h): return Data([0x4C]) + le(x) + le(y) + le(w) + le(h)
        case .canPlace: return Data([0x4D, 1])
        case .canImage: return Data([0x4E, 1])
        case .clipPart(let f, let d): return Data([0x4F, f]) + d
        case .later(let t): return Data([t])
        }
    }

    static func decode(_ d: Data) throws -> Msg {
        guard let type = d.first else { throw WireError.empty }
        let b = Data(d.dropFirst())
        func need(_ n: Int) throws { if b.count != n { throw b.count < n ? WireError.truncated : WireError.tooLong } }
        func text(_ max: Int) throws -> String {
            if b.count > max { throw WireError.tooLong }
            guard let s = String(data: b, encoding: .utf8) else { throw WireError.badText }
            return s
        }
        switch type {
        case 0x01: try need(4); return .ping(b.le(0))
        case 0x02: try need(4); return .pong(b.le(0))
        case 0x03: try need(64); return .auth(b)
        case 0x04: return .pairOk(name: try text(Wire.maxName))
        case 0x10: try need(8); return .screenInfo(width: b.le(0), height: b.le(4))
        case 0x11: try need(4); return .enter(x: b.le(0), y: b.le(2))
        case 0x12: try need(0); return .leave
        case 0x13: try need(4); return .mouseMove(x: b.le(0), y: b.le(2))
        case 0x14: try need(2); return .button(b[0], down: b[1] != 0)
        case 0x15: try need(4); return .wheel(dy: b.le(0), dx: b.le(2))
        case 0x16: try need(3); return .key(usage: b.le(0), down: b[2] != 0)
        case 0x17: try need(0); return .releaseAll
        case 0x20: return .clipText(try text(Wire.maxClip))
        case 0x30: try need(1); return .bye(b[0])
        case 0x40: return .displays(try readDisplays(b))
        case 0x41: try need(4); return .shift(b.le(0))
        case 0x42: if b.isEmpty { throw WireError.truncated }; return .canFiles
        case 0x43: return try readOffer(b)
        case 0x44: try need(0); return .dragProbe
        case 0x45: try need(4); return .dragCancel(b.le(0))
        case 0x46: try need(6); return .fileGet(id: b.le(0), item: b.le(4))
        case 0x47: try need(16); return .fileTotal(id: b.le(0), files: b.le(4), bytes: b.le(8))
        case 0x48:
            guard b.count >= 23 else { throw WireError.truncated }
            guard b.count <= 23 + Wire.maxPath else { throw WireError.tooLong }
            guard let path = String(data: b[23...], encoding: .utf8) else { throw WireError.badText }
            return .fileItem(id: b.le(0), item: b.le(4), dir: b[6] != 0, size: b.le(7), time: b.le(15), path: path)
        case 0x49:
            guard b.count > 4 else { throw WireError.truncated }
            guard b.count <= 4 + Wire.fileChunk else { throw WireError.tooLong }
            return .fileData(id: b.le(0), Data(b[4...]))
        case 0x4A: try need(7); return .fileDone(id: b.le(0), item: b.le(4), ok: b[6] == 0)
        case 0x4B: try need(12); return .fileAck(id: b.le(0), b.le(4))
        case 0x4C: try need(16); return .place(x: b.le(0), y: b.le(4), w: b.le(8), h: b.le(12))
        case 0x4D: if b.isEmpty { throw WireError.truncated }; return .canPlace
        case 0x4E: if b.isEmpty { throw WireError.truncated }; return .canImage
        case 0x4F:
            guard b.count > 1 else { throw WireError.truncated }
            guard b.count <= 1 + Picture.chunk else { throw WireError.tooLong }
            return .clipPart(flags: b[b.startIndex], Data(b.dropFirst()))
        case 0x50...0x6F: return .later(type)
        default: throw WireError.unknownType(type)
        }
    }
}

private func readOffer(_ b: Data) throws -> Msg {
    guard b.count >= 6 else { throw WireError.truncated }
    let n: UInt16 = b.le(4)
    var items: [DragItem] = [], at = 6
    guard n > 0 else { throw WireError.truncated }
    for _ in 0..<n {
        guard b.count >= at + 3 else { throw WireError.truncated }
        let end = at + 3 + Int(b.le(at + 1) as UInt16)
        guard b.count >= end else { throw WireError.truncated }
        guard let name = String(data: b[(at + 3)..<end], encoding: .utf8) else { throw WireError.badText }
        items.append(DragItem(name: name, dir: b[at] != 0)); at = end
    }
    if at != b.count { throw WireError.tooLong }
    return .dragOffer(id: b.le(0), items: items)
}

private func readDisplays(_ b: Data) throws -> Displays {
    guard b.count >= 5 else { throw WireError.truncated }
    guard (1...Displays.maxCount).contains(Int(b[4])) else { throw WireError.tooLong }
    var d = Displays(edge: b[0], active: b[1], scale: b.le(2), list: []), at = 5
    for _ in 0..<b[4] {
        guard b.count >= at + 17, b.count >= at + 17 + Int(b[at + 16]) else { throw WireError.truncated }
        let end = at + 17 + Int(b[at + 16])
        guard let name = String(data: b[(at + 17)..<end], encoding: .utf8) else { throw WireError.badText }
        let m = Monitor(x: b.le(at), y: b.le(at + 4), w: b.le(at + 8), h: b.le(at + 12), name: name)
        guard (1...100_000).contains(m.w), (1...100_000).contains(m.h), (-1_000_000...1_000_000).contains(m.x), (-1_000_000...1_000_000).contains(m.y) else { throw WireError.tooLong }
        d.list.append(m); at = end
    }
    if at != b.count { throw WireError.tooLong }
    return d
}

func le<T: FixedWidthInteger>(_ v: T) -> Data { withUnsafeBytes(of: v.littleEndian) { Data($0) } }

extension Data {
    /// 시작에서 `offset`만큼 떨어진 리틀 엔디언 정수. 길이는 부르는 쪽이 먼저 확인한다.
    func le<T: FixedWidthInteger>(_ offset: Int) -> T {
        var v = T.zero
        _ = Swift.withUnsafeMutableBytes(of: &v) { copyBytes(to: $0, from: startIndex + offset ..< startIndex + offset + MemoryLayout<T>.size) }
        return T(littleEndian: v)
    }
}
