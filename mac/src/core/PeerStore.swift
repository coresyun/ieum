import Foundation

/// 확인을 마친 상대 기기. 한 대만 저장한다.
struct Peer: Codable, Equatable {
    let deviceId: Data
    let publicKey: Data
    let name: String
}

final class PeerStore {
    private let file: URL
    private(set) var peer: Peer?

    init(file: URL) {
        self.file = file
        if let d = try? Data(contentsOf: file) { peer = try? JSONDecoder().decode(Peer.self, from: d) }
    }

    func save(_ p: Peer) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(p).write(to: file, options: .atomic)
        peer = p
    }

    func clear() throws {
        if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
        peer = nil
    }
}
