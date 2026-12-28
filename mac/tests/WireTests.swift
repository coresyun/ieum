import Foundation

let sampleMac = Displays(edge: 2, active: 1, scale: 100, list: [
    Monitor(x: 0, y: 0, w: 2752, h: 1152, name: "MONITOR-01"), Monitor(x: 561, y: 1152, w: 1680, h: 1092, name: "맥 내장 화면")])
let sampleWin = Displays(edge: 0, active: 0, scale: 150, list: [Monitor(x: -100, y: -20, w: 1080, h: 1920, name: "윈도우")])

let wireSamples: [(String, Msg)] = [
    ("ping", .ping(7)), ("pong", .pong(0xFFFF_FFFF)), ("auth", .auth(Data(repeating: 9, count: 64))),
    ("pairOk", .pairOk(name: "내 맥북")), ("pairOkEmpty", .pairOk(name: "")),
    ("screenInfo", .screenInfo(width: 1080, height: 1920)),
    ("enter", .enter(x: 65535, y: 0)), ("leave", .leave), ("mouseMove", .mouseMove(x: 1, y: 258)),
    ("button", .button(5, down: true)), ("wheel", .wheel(dy: -120, dx: 0)),
    ("key", .key(usage: 0x04, down: true)), ("keyUp", .key(usage: 0xE0, down: false)),
    ("releaseAll", .releaseAll), ("clipText", .clipText("이음 🙂\r\nabc")), ("bye", .bye(4)),
    ("displays", .displays(sampleMac)), ("later", .later(0x55)), ("shift", .shift(-420)), ("place", .place(x: -648, y: 0, w: 648, h: 1152)), ("canPlace", .canPlace),
    ("canImage", .canImage), ("clipPart", .clipPart(flags: 3, Data([9, 8, 7]))),
    ("canFiles", .canFiles), ("dragProbe", .dragProbe), ("dragCancel", .dragCancel(7)),
    ("dragOffer", .dragOffer(id: 0xDEADBEEF, items: [DragItem(name: "기획안.pdf", dir: false), DragItem(name: "사진", dir: true)])),
    ("fileGet", .fileGet(id: 7, item: 258)), ("fileTotal", .fileTotal(id: 7, files: 3, bytes: 5_000_000_000)),
    ("fileItem", .fileItem(id: 7, item: 1, dir: false, size: 5_000_000_000, time: 1_766_480_000_123, path: "하위/a b.txt")),
    ("fileFolder", .fileItem(id: 7, item: 0, dir: true, size: 0, time: -1, path: "")),
    ("fileData", .fileData(id: 7, Data([1, 2, 3]))), ("fileDone", .fileDone(id: 7, item: 1, ok: false)), ("fileAck", .fileAck(id: 7, 5_000_000_000)),
]

func wireTests() {
    for (name, m) in wireSamples { check((try? Msg.decode(m.encode())) == m, "wire roundtrip \(name)") }
    check(Msg.key(usage: 0x04, down: true).encode().hex == "16040001", "key bytes")
    check(Msg.wheel(dy: -120, dx: 0).encode().hex == "1588ff0000", "wheel bytes")
    check(Msg.enter(x: 65535, y: 0).encode().hex == "11ffff0000", "enter bytes")
    // 사진: 조각으로 나눴다가 모으면 그대로여야 한다
    var seed: UInt32 = 1
    let px = Data((0..<(700 * 500 * 4)).map { _ in seed = seed &* 1_664_525 &+ 1_013_904_223; return UInt8(seed >> 24) })      // 잘 눌리지 않는 그림
    // 윈도우가 누른 것과 바이트까지 같아야 서로 풀 수 있다(C# 검사에 같은 값이 있다)
    if let t = Picture.pack(width: 2, height: 2, bgra: Data(1...16)), case .clipPart(_, let d) = t[0] { check(d.hex == "020000000200000063646266616563e7e0e4e2e6e1e5e3170000", "picture bytes match windows \(d.hex)") } else { check(false, "tiny picture packs") }
    let parts = Picture.pack(width: 700, height: 500, bgra: px) ?? []
    var jn = Picture.Joiner(), got: (width: Int, height: Int, bgra: Data)?
    for p in parts { if case .clipPart(let f, let d) = p, let m = try? Msg.decode(p.encode()), m == p { got = jn.add(flags: f, d) ?? got } }
    check(parts.count > 1 && got?.width == 700 && got?.height == 500 && got?.bgra == px, "picture survives split and join (\(parts.count) parts)")
    var bad = Picture.Joiner()
    check(bad.add(flags: Picture.last, Data([1, 2, 3])) == nil, "a last part without a first is dropped")
    check(bad.add(flags: Picture.first | Picture.last, Data(repeating: 7, count: 40)) == nil, "garbage is not a picture")
    check(Picture.pack(width: 3, height: 3, bgra: Data(count: 5)) == nil, "wrong size is not packed")
    // 상대가 보낸 크기 값이 터무니없어도 죽지 않고 버린다. 적힌 크기보다 크게 풀리는 것도 버린다
    var huge = Picture.Joiner()
    check(huge.add(flags: Picture.first | Picture.last, Data(repeating: 0xFF, count: 8) + Data([1, 2, 3])) == nil, "absurd width and height are refused")
    let bomb = (try? (Data(count: 4_000_000) as NSData).compressed(using: .zlib) as Data) ?? Data()
    var lying = Picture.Joiner()
    check(!bomb.isEmpty && lying.add(flags: Picture.first | Picture.last, Data([1, 0, 0, 0, 1, 0, 0, 0]) + bomb) == nil, "a picture that unpacks larger than it says is refused")
    check(Picture.inflate(bomb, exactly: 4_000_000)?.count == 4_000_000 && Picture.inflate(bomb, exactly: 3_999_999) == nil, "unpacking stops at the stated size")
    throwsError("part too long") { _ = try Msg.decode(Data([0x4F, 1]) + Data(count: Picture.chunk + 1)) }
    throwsError("empty") { _ = try Msg.decode(Data()) }
    throwsError("unknown type") { _ = try Msg.decode(Data([0x7F])) }
    throwsError("truncated") { _ = try Msg.decode(Data([0x13, 0x01])) }
    throwsError("trailing bytes") { _ = try Msg.decode(Data([0x12, 0x00])) }
    throwsError("clip too long") { _ = try Msg.decode(Data([0x20]) + Data(repeating: 0x61, count: Wire.maxClip + 1)) }
    check((try? Msg.decode(Data([0x20]) + Data(repeating: 0x61, count: Wire.maxClip))) != nil, "clip max ok")
    throwsError("bad utf8") { _ = try Msg.decode(Data([0x20, 0xFF, 0xFE])) }
    throwsError("name too long") { _ = try Msg.decode(Data([0x04]) + Data(repeating: 0x61, count: 256)) }
    let raw = Msg.displays(sampleMac).encode()
    for n in 1..<raw.count { throwsError("displays cut at \(n)") { _ = try Msg.decode(raw.prefix(n)) } }
    let offer = Msg.dragOffer(id: 9, items: [DragItem(name: "가나", dir: false), DragItem(name: "b", dir: true)]).encode()
    for n in 1..<offer.count { throwsError("offer cut at \(n)") { _ = try Msg.decode(offer.prefix(n)) } }
    throwsError("offer trailing") { _ = try Msg.decode(offer + Data([0])) }
    throwsError("file data too long") { _ = try Msg.decode(Data([0x49, 1, 0, 0, 0]) + Data(count: Wire.fileChunk + 1)) }
    throwsError("file data empty") { _ = try Msg.decode(Data([0x49, 1, 0, 0, 0])) }
    throwsError("displays trailing") { _ = try Msg.decode(raw + Data([0])) }
    throwsError("displays none") { _ = try Msg.decode(Data([0x40, 0, 0, 100, 0, 0])) }
    throwsError("displays zero width") { _ = try Msg.decode(Msg.displays(Displays(list: [Monitor(x: 0, y: 0, w: 0, h: 5, name: "")])).encode()) }
    let long = Msg.displays(Displays(list: [Monitor(x: 0, y: 0, w: 1, h: 1, name: String(repeating: "가", count: 40))]))
    if case .displays(let d)? = try? Msg.decode(long.encode()) { check(d.list[0].name.count == 20, "long name cut at a letter") } else { check(false, "long name") }
    boardTests()
    // 앞이 잘린 Data(첫 번호가 0이 아님)도 읽을 수 있어야 한다
    check((try? Msg.decode((Data([0, 0]) + Msg.ping(3).encode()).dropFirst(2))) == .ping(3), "decode slice")
    Vectors.all["wire"] = wireSamples.map { ["name": $0.0, "hex": $0.1.encode().hex] }
}

func boardTests() {
    func make(_ h: Displays?, _ g: Displays?, linked: Bool = true, hostAway: Bool = false) -> Board { .make(host: h, guest: g, hostName: "맥", guestName: "윈도우", linked: linked, hostAway: hostAway) }
    let b = make(sampleMac, sampleWin)
    var cases: [[String: Any]] = []
    check(b.boxes.map(\.on) == [false, true, false], "pointer on built-in: \(b.boxes)")
    check(b.boxes[2].w == 720 && b.boxes[2].h == 1280 && b.boxes[2].size == "1080×1920", "windows drawn at its scale, labelled with pixels")
    check(b.boxes[2].x > 2752 && abs(b.boxes[2].y + 640 - 1122) < 0.01, "windows on the right, centred")
    var away = sampleMac; away.active = Displays.none
    check(make(away, sampleWin).boxes.map(\.on) == [false, false, true], "pointer on windows")
    let off = make(sampleMac, sampleWin, linked: false)
    check(off.boxes[2].size == "연결 안 됨" && !off.boxes[2].linked && off.boxes[1].on, "windows away")
    check(make(sampleMac, nil, linked: false).boxes.count == 3, "never met")
    for edge in 1...4 { for shift in [-9999.0, -300, 250, 9999] {
        var h = sampleMac; h.edge = UInt8(edge)
        let r = Board.make(host: h, guest: sampleWin, hostName: "맥", guestName: "윈도우", linked: true, hostAway: false, shift: shift)
        let side = edge < 3, g = r.boxes[2], hostLong = side ? 2244.0 : 2752.0, long = side ? g.h : g.w
        let hostStart = r.boxes.prefix(2).map { side ? $0.y : $0.x }.min()!
        let moved = (side ? g.y : g.x) + long / 2 - (hostStart + hostLong / 2), most = (hostLong + long) / 2 - min(hostLong, long) / 4
        check(abs(moved - min(max(shift, -most), most)) < 0.01, "board shift \(edge) \(shift): \(moved)")
        check(r.boxes.allSatisfy { $0.x >= -0.001 && $0.y >= -0.001 && $0.x + $0.w <= r.w + 0.001 && $0.y + $0.h <= r.h + 0.001 }, "shifted board fits \(edge) \(shift)")
        cases.append(["edge": edge, "active": 1, "linked": true, "guest": true, "away": false, "shift": shift, "text": boardText(r)])
    } }
    // 자리를 통째로 받은 그림: 맥 좌표 그대로 놓고, 윈도우는 그 크기에 맞춘다
    let fr = Board.make(host: sampleMac, guest: sampleWin, hostName: "맥", guestName: "윈도우", linked: true, hostAway: false, frame: (2752, 0, 648, 1152))
    check(fr.w == 3400 && fr.h == 2244 && fr.boxes[0].x == 0 && fr.boxes[2].x == 2752 && fr.boxes[2].y == 0 && abs(fr.boxes[2].w - 648) < 0.01 && abs(fr.boxes[2].h - 1152) < 0.01, "board with a frame \(fr)")
    for f in [(2752.0, 0.0, 648.0, 1152.0), (-648, 0, 648, 1152), (2241, 1152, 614.25, 1092), (561, -900, 506.25, 900), (300.5, 2244, 1080, 1920)] {
        let r = Board.make(host: sampleMac, guest: sampleWin, hostName: "맥", guestName: "윈도우", linked: true, hostAway: false, frame: f)
        check(r.boxes.allSatisfy { $0.x >= -0.001 && $0.y >= -0.001 && $0.x + $0.w <= r.w + 0.001 && $0.y + $0.h <= r.h + 0.001 }, "framed board fits \(f)")
        check(abs(r.boxes[2].x - r.boxes[0].x - f.0) < 0.01 && abs(r.boxes[2].y - r.boxes[0].y - f.1) < 0.01, "framed board keeps the offset \(f)")
        cases.append(["edge": 2, "active": 1, "linked": true, "guest": true, "away": false, "shift": 0, "frame": [f.0, f.1, f.2, f.3], "text": boardText(r)])
    }
    for edge in 0...4 { for active in [0, 1, 255] { for linked in [true, false] { for (g, a) in [(sampleWin, false), (nil, false), (sampleWin, true)] as [(Displays?, Bool)] {
        var h = sampleMac; h.edge = UInt8(edge); h.active = UInt8(active)
        let r = make(h, g, linked: linked, hostAway: a)
        check(r.boxes.allSatisfy { $0.x >= -0.001 && $0.y >= -0.001 && $0.x + $0.w <= r.w + 0.001 && $0.y + $0.h <= r.h + 0.001 }, "board fits edge \(edge)")
        for i in 0..<r.boxes.count { for j in 0..<i {
            let p = r.boxes[i], q = r.boxes[j]
            check(p.x + p.w <= q.x + 0.001 || q.x + q.w <= p.x + 0.001 || p.y + p.h <= q.y + 0.001 || q.y + q.h <= p.y + 0.001, "boxes do not overlap edge \(edge)")
        } }
        check(r.boxes.filter(\.on).count == 1, "exactly one lit \(edge) \(active) \(linked) \(a)")
        cases.append(["edge": edge, "active": active, "linked": linked, "guest": g != nil, "away": a, "shift": 0, "text": boardText(r)])
    } } } }
    Vectors.all["board"] = cases
}
func boardText(_ b: Board) -> String {
    func n(_ v: Double) -> String { String(Int((v * 10).rounded())) }
    return ([n(b.w), n(b.h)] + b.boxes.flatMap { [n($0.x), n($0.y), n($0.w), n($0.h), $0.name, $0.size, $0.on ? "1" : "0", $0.linked ? "1" : "0"] }).joined(separator: "|")
}
