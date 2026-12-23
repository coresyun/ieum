using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using Ieum.Core;

namespace Ieum.Probe;

static partial class SelfTest
{
    static void CryptoTests(bool writeVectors)
    {
        var file = Path.Combine(TempDir(), "sub", "identity.bin");
        var a = Identity.LoadOrCreate(file, new PlainProtector());
        var b = Identity.LoadOrCreate(file, new PlainProtector());
        Check(a.DeviceId.SequenceEqual(b.DeviceId) && a.PublicKey.SequenceEqual(b.PublicKey), "identity persists");
        Check(a.DeviceId.Length == 16 && a.PublicKey.Length == 65 && a.PublicKey[0] == 4, "identity sizes");
        File.WriteAllBytes(file, [1, 2, 3]);
        Throws<InvalidDataException>("broken identity file", () => Identity.LoadOrCreate(file, new PlainProtector()));

        var v = Vectors("crypto");
        string S(string k) => v.GetProperty(k).GetString()!;
        byte[] H(string k) => Convert.FromHexString(S(k));
        byte[] pubW = H("pubW"), pubM = H("pubM"), statW = Fill(65, 3), statM = Fill(65, 4), nW = Fill(32, 5), nM = Fill(32, 6);

        Check(Handshake.Commit(statW, pubW, nW).SequenceEqual(H("commit")), "commit matches mac");
        Check(Handshake.Sas(statW, pubW, nW, statM, pubM, nM) == S("sas"), "sas matches mac");
        using var ephW = ECDiffieHellman.Create(new ECParameters
        {
            Curve = ECCurve.NamedCurves.nistP256, D = Fill(32, 1), Q = new ECPoint { X = pubW[1..33], Y = pubW[33..] },
        });
        var keys = Handshake.DeriveKeys(Handshake.SharedX(ephW, pubM), nW, nM);
        Check(keys.W2M.SequenceEqual(H("w2m")) && keys.M2W.SequenceEqual(H("m2w")), "derived keys match mac");
        var digest = Handshake.AuthDigest(0x57, Encoding.UTF8.GetBytes("hello"));
        Check(digest.SequenceEqual(H("digest")), "auth digest matches mac");

        var win = new FrameCipher(keys.W2M, keys.M2W);
        byte[] f0 = H("frame0"), f1 = H("frame1");
        Check(Encoding.UTF8.GetString(win.Open(f0.AsSpan(4))) == "first", "open mac frame 0");
        Throws<CryptographicException>("replay rejected", () => win.Open(f0.AsSpan(4)));
        var win2 = new FrameCipher(keys.W2M, keys.M2W);
        Throws<CryptographicException>("reorder rejected", () => win2.Open(f1.AsSpan(4)));
        var bad = f0[4..]; bad[2] ^= 1;
        Throws<CryptographicException>("tampered rejected", () => new FrameCipher(keys.W2M, keys.M2W).Open(bad));
        Throws<CryptographicException>("short body rejected", () => win2.Open([1, 2, 3]));
        Throws<CryptographicException>("too long rejected", () => win2.Open(new byte[Wire.MaxFrame + 1]));
        var macSide = new FrameCipher(keys.M2W, keys.W2M);
        Check(macSide.Seal(Encoding.UTF8.GetBytes("first")).SequenceEqual(f0), "seal 0 same bytes as mac");
        Check(macSide.Seal(Encoding.UTF8.GetBytes("second")).SequenceEqual(f1), "seal 1 same bytes as mac");

        Check(Handshake.Verify(H("macSignature"), digest, H("macPublic")), "mac signature verified");
        Check(!Handshake.Verify(H("macSignature"), digest, a.PublicKey), "wrong key rejected");
        Check(!Handshake.Verify(H("macSignature"), digest, new byte[65]), "invalid key rejected");
        var sig = a.Sign(digest);
        Check(sig.Length == 64 && Handshake.Verify(sig, digest, a.PublicKey), "sign/verify");
        if (writeVectors)
            File.WriteAllText("tools/vectors_cs.json", JsonSerializer.Serialize(new Dictionary<string, string>
            {
                ["public"] = Convert.ToHexStringLower(a.PublicKey), ["signature"] = Convert.ToHexStringLower(sig),
            }));
    }
}
