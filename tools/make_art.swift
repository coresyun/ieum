// 안내 창에 쓰는 글자와 아이콘의 윤곽선만 뽑아 작은 파일로 만든다.
// 문구를 바꾸면 다시 돌린다: swift tools/make_art.swift   → windows/Ieum.Core/Ui/art.bin
import CoreText
import Foundation
import SystemConfiguration

let root = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().deletingLastPathComponent()
let ui = root.appendingPathComponent("windows/Ieum.Core/Ui")
let icons = root.appendingPathComponent("tools/icons-f7")   // Framework7 Icons (MIT), 쓰는 것만 담아 둠
var out = Data()
func u8(_ v: Int) { out.append(UInt8(v)) }
func i16(_ v: Double) { let n = Int16((v * 1000).rounded()); withUnsafeBytes(of: n.littleEndian) { out.append(contentsOf: $0) } }
func u16(_ v: Int) { withUnsafeBytes(of: UInt16(v).littleEndian) { out.append(contentsOf: $0) } }
typealias Op = (Character, [Double])
func write(_ advance: Double, _ ops: [Op]) { i16(advance); u16(ops.count); for (c, v) in ops { u8(Int(c.asciiValue!)); v.forEach(i16) } }

// 화면 코드의 따옴표 안 글자 + 숫자
let source = try! ["Ui/PanelView.cs", "Ui/CardView.cs", "Board.cs"].map { try String(contentsOf: root.appendingPathComponent("windows/Ieum.Core/" + $0), encoding: .utf8) }.joined()
var chars = Set("0123456789" + "맥 내장 화면" + "윈도우")      // 뒤의 둘은 모니터 이름
let mac = (SCDynamicStoreCopyComputerName(nil, nil) as String? ?? "").filter { $0.isLetter }      // 이 맥의 이름도 윈도우 창에 나온다. 이름을 바꾸면 다시 돌린다
for m in source.matches(of: #/"([^"\n]*)"/#) { chars.formUnion(m.1) }
let list = chars.sorted()
// 모니터 이름은 미리 알 수 없으므로 그 굵기(SemiBold)에만 영문·기호를 모두 넣는다
let names = chars.union(mac).union((32...126).map { Character(UnicodeScalar($0)) }).sorted()
u16(list.count * 2 + names.count)
for (w, name) in ["Pretendard-Medium", "Pretendard-SemiBold", "Pretendard-Bold"].enumerated() {
    let font = CTFontCreateWithName(name as CFString, 1000, nil)
    precondition(CTFontCopyPostScriptName(font) as String == name, "글꼴 없음: \(name)")
    for ch in w == 1 ? names : list {
        var u = Array(String(ch).utf16), g = [CGGlyph](repeating: 0, count: u.count)
        precondition(u.count == 1 && CTFontGetGlyphsForCharacters(font, &u, &g, 1), "\(name)에 없는 글자: \(ch)")
        var ops: [Op] = [], last = CGPoint.zero
        func n(_ p: CGPoint) -> [Double] { [p.x / 1000, -p.y / 1000] }
        CTFontCreatePathForGlyph(font, g[0], nil)?.applyWithBlock { e in
            let p = e.pointee.points
            switch e.pointee.type {
            case .moveToPoint: ops.append(("M", n(p[0]))); last = p[0]
            case .addLineToPoint: ops.append(("L", n(p[0]))); last = p[0]
            case .addQuadCurveToPoint:
                let a = CGPoint(x: last.x + (p[0].x - last.x) * 2 / 3, y: last.y + (p[0].y - last.y) * 2 / 3)
                let b = CGPoint(x: p[1].x + (p[0].x - p[1].x) * 2 / 3, y: p[1].y + (p[0].y - p[1].y) * 2 / 3)
                ops.append(("C", n(a) + n(b) + n(p[1]))); last = p[1]
            case .addCurveToPoint: ops.append(("C", n(p[0]) + n(p[1]) + n(p[2]))); last = p[2]
            default: break
            }
        }
        u8(w); u16(Int(u[0]))
        write(CTFontGetAdvancesForGlyphs(font, .horizontal, g, nil, 1) / 1000, ops)
    }
}

// 아이콘: 실제 모양의 가운데가 (0,0), 56칸이 1이 되게 옮긴다. 화살표 포인터만 끝점이 (0,0)
let set = [("swap", "arrow_right_arrow_left"), ("wifi", "wifi"), ("speaker", "speaker_2_fill"), ("up", "chevron_up"),
           ("right", "chevron_right"), ("xmark", "xmark"), ("laptop", "device_laptop"), ("pointer", "cursor_rays"),
           ("doc", "doc_text_fill"), ("check", "checkmark_alt_circle_fill"), ("warn", "exclamationmark_circle_fill"),
           ("more", "ellipsis"), ("keyboard", "keyboard"), ("power", "power"), ("control", "control"), ("option", "option"),
           ("replace", "arrow_2_squarepath"), ("edge", "arrow_right_to_line"), ("folder", "folder")]
u8(set.count)
for (name, file) in set {
    let svg = try! String(contentsOf: icons.appendingPathComponent(file + ".svg"), encoding: .utf8)
    var ops: [Op] = []
    for d in svg.matches(of: #/\sd="([^"]*)"/#) {
        var cmd: Character = "M", v: [Double] = [], x = 0.0, y = 0.0
        for tok in String(d.1).matches(of: #/[A-Za-z]|-?(?:\d+\.?\d*|\.\d+)(?:e-?\d+)?/#).map({ String($0.0) }) {
            if let c = tok.first, c.isLetter { cmd = c; precondition("MLHVCZz".contains(c), "\(file): \(c)"); v = []; continue }
            v.append(Double(tok)!)
            switch (cmd, v.count) {
            case ("H", 1): x = v[0]; ops.append(("L", [x, y])); v = []
            case ("V", 1): y = v[0]; ops.append(("L", [x, y])); v = []
            case ("M", 2), ("L", 2): (x, y) = (v[0], v[1]); ops.append((cmd, v)); v = []; if cmd == "M" { cmd = "L" }
            case ("C", 6): (x, y) = (v[4], v[5]); ops.append(("C", v)); v = []
            default: break
            }
        }
    }
    if name == "pointer" {                       // 둘레의 빛살을 빼고 화살표만
        let from = ops.firstIndex { $0.0 == "M" && abs($0.1[0] - 40) < 0.1 }!
        let to = ops[(from + 1)...].firstIndex { $0.0 == "M" }!
        ops = Array(ops[from..<to])
    }
    let xs = ops.map { $0.1[$0.1.count - 2] }, ys = ops.map { $0.1[$0.1.count - 1] }
    let cx = name == "pointer" ? xs.min()! : (xs.min()! + xs.max()!) / 2, cy = name == "pointer" ? ys.min()! : (ys.min()! + ys.max()!) / 2
    let size = name == "pointer" ? ys.max()! - ys.min()! : 56
    u8(name.utf8.count); out.append(contentsOf: name.utf8)
    var moved: [Op] = []
    for (c, v) in ops {
        var m: [Double] = []
        for (i, a) in v.enumerated() { m.append((a - (i % 2 == 0 ? cx : cy)) / size) }
        moved.append((c, m))
    }
    write(0, moved)
}
try! out.write(to: ui.appendingPathComponent("art.bin"))
print("글자 \(list.count)개 × 3, 아이콘 \(set.count)개, \(out.count / 1024)KB")
