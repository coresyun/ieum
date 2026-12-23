using System.Buffers.Binary;
using System.Security.Cryptography;

namespace Ieum.Core;

public interface IKeyProtector { byte[] Protect(byte[] d); byte[] Unprotect(byte[] d); }

/// <summary>맥에서 시험할 때만 쓴다. 윈도우 앱은 DPAPI를 쓴다.</summary>
public sealed class PlainProtector : IKeyProtector
{
    public byte[] Protect(byte[] d) => d;
    public byte[] Unprotect(byte[] d) => d;
}

/// <summary>이 기기의 번호와 서명 열쇠. 파일 내용 = 기기 번호 16B + 개인 열쇠(PKCS#8).</summary>
public sealed class Identity
{
    public byte[] DeviceId { get; }
    public byte[] PublicKey { get; }
    readonly ECDsa key;

    Identity(byte[] deviceId, ECDsa key)
    {
        DeviceId = deviceId; this.key = key;
        PublicKey = Handshake.ToX963(key.ExportParameters(false).Q);
    }

    public byte[] Sign(byte[] digest) { lock (key) return key.SignData(digest, HashAlgorithmName.SHA256); }   // r‖s 64바이트. 맥 CryptoKit처럼 한 번 더 해시한다

    public static Identity LoadOrCreate(string path, IKeyProtector p)
    {
        if (File.Exists(path))
        {
            try
            {
                var d = p.Unprotect(File.ReadAllBytes(path));
                if (d.Length <= 16) throw new InvalidDataException("기기 열쇠 파일이 망가짐");
                var k = ECDsa.Create();
                k.ImportPkcs8PrivateKey(d.AsSpan(16), out _);
                return new Identity(d[..16], k);
            }
            catch (CryptographicException e) { throw new InvalidDataException("기기 열쇠 파일이 망가짐", e); }
        }
        var key = ECDsa.Create(ECCurve.NamedCurves.nistP256);
        var id = new Identity(RandomNumberGenerator.GetBytes(16), key);
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        File.WriteAllBytes(path, p.Protect([.. id.DeviceId, .. key.ExportPkcs8PrivateKey()]));
        return id;
    }
}

public static class Handshake
{
    public const byte RoleWindows = 0x57, RoleMac = 0x4D;

    public static byte[] ToX963(ECPoint q) => [4, .. q.X!, .. q.Y!];

    static ECParameters FromX963(byte[] pub)
    {
        if (pub.Length != 65 || pub[0] != 4) throw new CryptographicException("공개 열쇠 형식이 잘못됨");
        return new ECParameters { Curve = ECCurve.NamedCurves.nistP256, Q = new ECPoint { X = pub[1..33], Y = pub[33..] } };
    }

    public static byte[] Commit(byte[] staticW, byte[] ephW, byte[] nonceW) =>
        SHA256.HashData([.. staticW, .. ephW, .. nonceW]);

    /// <summary>양쪽 화면에 똑같이 뜨는 6자리 숫자.</summary>
    public static string Sas(byte[] staticW, byte[] ephW, byte[] nonceW, byte[] staticM, byte[] ephM, byte[] nonceM)
    {
        var h = SHA256.HashData([.. "IEUM-SAS"u8, .. staticW, .. ephW, .. nonceW, .. staticM, .. ephM, .. nonceM]);
        return (BinaryPrimitives.ReadUInt32BigEndian(h) % 1_000_000).ToString("D6");
    }

    public static byte[] SharedX(ECDiffieHellman mine, byte[] otherPublic)
    {
        using var other = ECDiffieHellman.Create(FromX963(otherPublic));
        using var pub = other.PublicKey;
        return mine.DeriveRawSecretAgreement(pub);
    }

    public static (byte[] W2M, byte[] M2W) DeriveKeys(byte[] sharedX, byte[] nonceW, byte[] nonceM)
    {
        byte[] salt = [.. nonceW, .. nonceM];
        byte[] Key(ReadOnlySpan<byte> info) => HKDF.DeriveKey(HashAlgorithmName.SHA256, sharedX, 32, salt, info.ToArray());
        return (Key("IEUM v1 W2M"u8), Key("IEUM v1 M2W"u8));
    }

    public static byte[] AuthDigest(byte role, byte[] transcript) =>
        SHA256.HashData([.. "IEUM-AUTH"u8, role, .. transcript]);

    public static bool Verify(byte[] signature, byte[] digest, byte[] publicKey)
    {
        try
        {
            using var k = ECDsa.Create(FromX963(publicKey));
            return k.VerifyData(digest, signature, HashAlgorithmName.SHA256);
        }
        catch (CryptographicException) { return false; }
    }
}

/// <summary>프레임 하나 = 길이 4B + (암호문 + 태그 16B). 번호표가 1씩 올라서 순서가 바뀌거나 되풀이되면 풀리지 않는다.</summary>
public sealed class FrameCipher(byte[] sendKey, byte[] recvKey) : IDisposable
{
    readonly AesGcm send = new(sendKey, 16), recv = new(recvKey, 16);
    ulong sendCount, recvCount;

    static byte[] Nonce(ulong n)
    {
        var r = new byte[12];
        BinaryPrimitives.WriteUInt64LittleEndian(r.AsSpan(4), n);
        return r;
    }

    public byte[] Seal(ReadOnlySpan<byte> plain)
    {
        var f = new byte[4 + plain.Length + 16];
        BinaryPrimitives.WriteUInt32LittleEndian(f, (uint)(plain.Length + 16));
        send.Encrypt(Nonce(sendCount++), plain, f.AsSpan(4, plain.Length), f.AsSpan(4 + plain.Length), f.AsSpan(0, 4));
        return f;
    }

    public byte[] Open(ReadOnlySpan<byte> body)
    {
        if (body.Length > Wire.MaxFrame) throw new CryptographicException("프레임이 너무 김");
        if (body.Length < 16) throw new CryptographicException("프레임이 너무 짧음");
        Span<byte> length = stackalloc byte[4];
        BinaryPrimitives.WriteUInt32LittleEndian(length, (uint)body.Length);
        var plain = new byte[body.Length - 16];
        recv.Decrypt(Nonce(recvCount), body[..^16], body[^16..], plain, length);
        recvCount++;
        return plain;
    }

    public void Dispose() { send.Dispose(); recv.Dispose(); }
}
