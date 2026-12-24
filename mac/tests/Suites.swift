import Foundation

func runAll() {
    let args = CommandLine.arguments
    let only = args.firstIndex(of: "--only").map { args[$0 + 1] }
    func suite(_ name: String, _ body: () -> Void) { if only == nil || only == name { body() } }
    suite("core") { logTests(); wireTests(); cryptoTests(); healthTests() }
    suite("monitors") { monitorTests() }
    suite("pair") { linkPairTests() }
    suite("replace") { linkReplaceTests() }
    suite("lost") { linkLostTests() }
    suite("takeover") { linkTakeoverTests() }
    suite("bad") { linkBadTests() }
    suite("stranger") { linkStrangerTests() }
    suite("silent") { linkSilentTests() }
    suite("find") { linkFindTests() }
    suite("clip") { clipTests() }
    suite("files") { fileTests() }
    suite("fileslost") { fileLostTests() }
    suite("switch") { switchTests() }
    suite("switchlink") { switchLinkTests() }
    if args.contains("--write-vectors") { Vectors.save() }
}

/// 두 언어가 같이 맞춰 보는 값. --write-vectors 일 때만 파일에 쓴다.
enum Vectors {
    static var all: [String: Any] = [:]
    static let file = URL(fileURLWithPath: "tools/vectors.json")
    static func save() {
        let d = try! JSONSerialization.data(withJSONObject: all, options: [.prettyPrinted, .sortedKeys])
        try! d.write(to: file)
    }
}
