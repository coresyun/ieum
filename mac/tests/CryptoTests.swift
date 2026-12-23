import CryptoKit
import Foundation

func cryptoTests() {
    // 기기 열쇠
    let file = tempDir().appendingPathComponent("sub/identity.key")
    let a = try! Identity.loadOrCreate(at: file), b = try! Identity.loadOrCreate(at: file)
    check(a.deviceId == b.deviceId && a.publicKey == b.publicKey, "identity persists")
    check(a.deviceId.count == 16 && a.publicKey.count == 65, "identity sizes")
    let perm = (try! FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as! NSNumber).intValue
    check(perm == 0o600, "identity file 0600")
    try! Data([1, 2, 3]).write(to: file)
    throwsError("broken identity file") { _ = try Identity.loadOrCreate(at: file) }

    // 손잡기 계산
    let ephW = try! P256.KeyAgreement.PrivateKey(rawRepresentation: Data(repeating: 1, count: 32))
    let ephM = try! P256.KeyAgreement.PrivateKey(rawRepresentation: Data(repeating: 2, count: 32))
    let pubW = ephW.publicKey.x963Representation, pubM = ephM.publicKey.x963Representation
    let statW = Data(repeating: 3, count: 65), statM = Data(repeating: 4, count: 65)
    let nW = Data(repeating: 5, count: 32), nM = Data(repeating: 6, count: 32)
    let commit = Handshake.commit(staticW: statW, ephW: pubW, nonceW: nW)
    let sas = Handshake.sas(staticW: statW, ephW: pubW, nonceW: nW, staticM: statM, ephM: pubM, nonceM: nM)
    check(sas.count == 6 && sas.allSatisfy { $0.isASCII && $0.isNumber }, "sas is 6 digits: \(sas)")
    let other = Handshake.sas(staticW: statW, ephW: pubW, nonceW: nW, staticM: statM, ephM: pubW, nonceM: nM)
    check(sas != other, "sas changes with keys")
    let k1 = Handshake.deriveKeys(shared: try! ephW.sharedSecretFromKeyAgreement(with: ephM.publicKey), nonceW: nW, nonceM: nM)
    let k2 = Handshake.deriveKeys(shared: try! ephM.sharedSecretFromKeyAgreement(with: ephW.publicKey), nonceW: nW, nonceM: nM)
    check(k1.w2m == k2.w2m && k1.m2w == k2.m2w && k1.w2m != k1.m2w, "derived keys agree and differ by direction")
    let digest = Handshake.authDigest(role: 0x57, transcript: Data("hello".utf8))
    check(digest != Handshake.authDigest(role: 0x4D, transcript: Data("hello".utf8)), "auth digest differs by role")

    // 프레임 암호화
    var mac = FrameCipher(sendKey: k1.m2w, recvKey: k1.w2m), win = FrameCipher(sendKey: k1.w2m, recvKey: k1.m2w)
    let f0 = mac.seal(Data("first".utf8)), f1 = mac.seal(Data("second".utf8))
    check(Int(f0.le(0) as UInt32) == f0.count - 4, "length prefix")
    check((try? win.open(body: f0.dropFirst(4))) == Data("first".utf8), "open first")
    throwsError("replay rejected") { _ = try win.open(body: f0.dropFirst(4)) }
    var win2 = FrameCipher(sendKey: k1.w2m, recvKey: k1.m2w)
    throwsError("reorder rejected") { _ = try win2.open(body: f1.dropFirst(4)) }
    var win3 = FrameCipher(sendKey: k1.w2m, recvKey: k1.m2w)
    var bad = Data(f0.dropFirst(4)); bad[2] ^= 1
    throwsError("tampered rejected") { _ = try win3.open(body: bad) }
    throwsError("short body rejected") { _ = try win3.open(body: Data([1, 2, 3])) }
    do { _ = try win3.open(body: Data(count: Wire.maxFrame + 1)); check(false, "too long") }
    catch CryptoError.tooLong { check(true, "too long") } catch { check(false, "too long kind") }

    // 서명
    let key = P256.Signing.PrivateKey()
    let sig = Handshake.sign(digest, with: key)
    check(sig.count == 64 && Handshake.verify(sig, digest: digest, publicKey: key.publicKey.x963Representation), "sign/verify")
    check(!Handshake.verify(sig, digest: digest, publicKey: P256.Signing.PrivateKey().publicKey.x963Representation), "wrong key rejected")
    check(!Handshake.verify(sig, digest: digest, publicKey: Data(count: 65)), "invalid key rejected")

    Vectors.all["crypto"] = [
        "pubW": pubW.hex, "pubM": pubM.hex, "commit": commit.hex, "sas": sas,
        "w2m": k1.w2m.withUnsafeBytes { Data($0) }.hex, "m2w": k1.m2w.withUnsafeBytes { Data($0) }.hex,
        "digest": digest.hex, "frame0": f0.hex, "frame1": f1.hex,
        "macPublic": key.publicKey.x963Representation.hex, "macSignature": sig.hex,
    ]
    if let d = try? Data(contentsOf: URL(fileURLWithPath: "tools/vectors_cs.json")),
       let cs = try? JSONSerialization.jsonObject(with: d) as? [String: String] {
        check(Handshake.verify(Data(hex: cs["signature"]!), digest: digest, publicKey: Data(hex: cs["public"]!)), "C# signature verified")
    } else if !CommandLine.arguments.contains("--write-vectors") { check(false, "vectors_cs.json missing") }
}
