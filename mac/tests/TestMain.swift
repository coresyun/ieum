import Foundation

var passed = 0
var failed = 0
func check(_ cond: Bool, _ name: String) {
    if cond { passed += 1 } else { failed += 1; print("FAIL \(name)") }
}
func throwsError(_ name: String, _ body: () throws -> Void) {
    do { try body(); check(false, name) } catch { check(true, name) }
}
func tempDir() -> URL {
    let u = FileManager.default.temporaryDirectory.appendingPathComponent("ieum-test-\(UUID().uuidString)")
    try! FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
    return u
}
extension Data {
    var hex: String { map { String(format: "%02x", $0) }.joined() }
    init(hex: String) {
        var d = Data(); var i = hex.startIndex
        while i < hex.endIndex { let j = hex.index(i, offsetBy: 2); d.append(UInt8(hex[i..<j], radix: 16)!); i = j }
        self = d
    }
}

@main struct Tests {
    static func main() {
        setvbuf(stdout, nil, _IOLBF, 0)
        runAll()
        if failed > 0 { print("FAILED \(failed), passed \(passed)"); exit(1) }
        print("ALL PASS (\(passed))")
    }
}
