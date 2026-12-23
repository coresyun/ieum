import Foundation

func logTests() {
    let dir = tempDir()
    let file = dir.appendingPathComponent("log.txt")
    Log.start(dir: dir)
    Log.write("a", "b")
    let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
    check(text.contains("\ta\tb\n"), "log line format")
    Log.write("줄", "바꿈\n둘째")
    let t2 = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
    check(t2.split(separator: "\n").count == 2, "log detail stays on one line")
    let big = String(repeating: "x", count: 100_000)
    for _ in 0..<35 { Log.write("big", big) }   // 1MB를 세 번 넘김
    let names = try! FileManager.default.contentsOfDirectory(atPath: dir.path).sorted()
    check(names == ["log.old.txt", "log.txt"], "only two log files: \(names)")
    let size = (try! FileManager.default.attributesOfItem(atPath: file.path)[.size] as! NSNumber).intValue
    check(size < 1_048_576, "log.txt under 1MB: \(size)")
}
