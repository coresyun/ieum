import CryptoKit
import Foundation

enum CryptoError: Error { case badTag, tooLong, badFile }

/// 이 기기의 번호와 서명 열쇠. 파일 = 기기 번호 16B + 개인 열쇠 32B, 이 사용자만 읽을 수 있다.
struct Identity {
    let deviceId: Data
    let signingKey: P256.Signing.PrivateKey
    var publicKey: Data { signingKey.publicKey.x963Representation }

    static func loadOrCreate(at file: URL) throws -> Identity {
        let fm = FileManager.default
        if fm.fileExists(atPath: file.path) {
            let d = try Data(contentsOf: file)
            guard d.count == 48 else { throw CryptoError.badFile }
            return Identity(deviceId: d.prefix(16), signingKey: try .init(rawRepresentation: d.suffix(32)))
        }
        let id = Identity(deviceId: randomBytes(16), signingKey: .init())
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let ok = fm.createFile(atPath: file.path, contents: id.deviceId + id.signingKey.rawRepresentation,
                               attributes: [.posixPermissions: 0o600])
        guard ok else { throw CryptoError.badFile }
        return id
    }
}

func randomBytes(_ n: Int) -> Data {
    var g = SystemRandomNumberGenerator()
    return Data((0..<n).map { _ in UInt8.random(in: 0...255, using: &g) })
}

enum Handshake {
    static let roleWindows: UInt8 = 0x57, roleMac: UInt8 = 0x4D

    static func commit(staticW: Data, ephW: Data, nonceW: Data) -> Data {
        Data(SHA256.hash(data: staticW + ephW + nonceW))
    }

    /// 양쪽 화면에 똑같이 뜨는 6자리 숫자.
    static func sas(staticW: Data, ephW: Data, nonceW: Data, staticM: Data, ephM: Data, nonceM: Data) -> String {
        let h = Data(SHA256.hash(data: Data("IEUM-SAS".utf8) + staticW + ephW + nonceW + staticM + ephM + nonceM))
        let n = h.prefix(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) } % 1_000_000
        return String(format: "%06u", n)
    }

    static func deriveKeys(shared: SharedSecret, nonceW: Data, nonceM: Data) -> (w2m: SymmetricKey, m2w: SymmetricKey) {
        func key(_ info: String) -> SymmetricKey {
            shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: nonceW + nonceM, sharedInfo: Data(info.utf8), outputByteCount: 32)
        }
        return (key("IEUM v1 W2M"), key("IEUM v1 M2W"))
    }

    static func authDigest(role: UInt8, transcript: Data) -> Data {
        Data(SHA256.hash(data: Data("IEUM-AUTH".utf8) + Data([role]) + transcript))
    }

    static func sign(_ digest: Data, with key: P256.Signing.PrivateKey) -> Data {
        try! key.signature(for: digest).rawRepresentation
    }

    static func verify(_ signature: Data, digest: Data, publicKey: Data) -> Bool {
        guard let key = try? P256.Signing.PublicKey(x963Representation: publicKey),
              let sig = try? P256.Signing.ECDSASignature(rawRepresentation: signature) else { return false }
        return key.isValidSignature(sig, for: digest)
    }
}

/// 프레임 하나 = 길이 4B + (암호문 + 태그 16B). 번호표가 1씩 올라서 순서가 바뀌거나 되풀이되면 풀리지 않는다.
struct FrameCipher {
    private let sendKey: SymmetricKey, recvKey: SymmetricKey
    private var sendCount: UInt64 = 0, recvCount: UInt64 = 0

    init(sendKey: SymmetricKey, recvKey: SymmetricKey) { self.sendKey = sendKey; self.recvKey = recvKey }

    private static func nonce(_ n: UInt64) -> AES.GCM.Nonce { try! AES.GCM.Nonce(data: Data(count: 4) + le(n)) }

    mutating func seal(_ plain: Data) -> Data {
        let length = le(UInt32(plain.count + 16))
        let box = try! AES.GCM.seal(plain, using: sendKey, nonce: Self.nonce(sendCount), authenticating: length)
        sendCount += 1
        return length + box.ciphertext + box.tag
    }

    mutating func open(body: Data) throws -> Data {
        guard body.count <= Wire.maxFrame else { throw CryptoError.tooLong }
        guard body.count >= 16,
              let box = try? AES.GCM.SealedBox(nonce: Self.nonce(recvCount), ciphertext: body.dropLast(16), tag: body.suffix(16)),
              let plain = try? AES.GCM.open(box, using: recvKey, authenticating: le(UInt32(body.count)))
        else { throw CryptoError.badTag }
        recvCount += 1
        return plain
    }
}
