using System.Buffers.Binary;
using System.IO.Compression;

namespace Ieum.Core;

/// <summary>클립보드 사진을 주고받는 꼴. 너비·높이(각 4바이트) 뒤에, 위에서 아래로 한 점에 4바이트(파랑·초록·빨강·안 씀)씩 늘어놓은 것을 눌러 담는다.
/// 한 번에 보내기에는 커서 조각(ClipPart)으로 나눈다. 스위프트의 Picture와 같은 값이 나와야 한다.</summary>
public static class Picture
{
    public const int MaxPixels = 40_000_000, MaxBytes = 64 << 20, Chunk = 262_144;
    public const byte First = 1, Last = 2;
    public sealed record Image(int W, int H, byte[] Bgra);

    /// <summary>너무 크면 null.</summary>
    public static List<ClipPart>? Pack(Image p)
    {
        if (p.W <= 0 || p.H <= 0 || (long)p.W * p.H > MaxPixels || p.Bgra.Length != p.W * p.H * 4) return null;
        using var all = new MemoryStream();
        Span<byte> head = stackalloc byte[8];
        BinaryPrimitives.WriteUInt32LittleEndian(head, (uint)p.W); BinaryPrimitives.WriteUInt32LittleEndian(head[4..], (uint)p.H);
        all.Write(head);
        using (var z = new DeflateStream(all, CompressionLevel.Fastest, leaveOpen: true)) z.Write(p.Bgra);
        if (all.Length > MaxBytes) return null;
        var bytes = all.ToArray();
        List<ClipPart> parts = [];
        for (var at = 0; at < bytes.Length;)
        {
            var end = Math.Min(at + Chunk, bytes.Length);
            parts.Add(new ClipPart((byte)((at == 0 ? First : 0) | (end == bytes.Length ? Last : 0)), bytes[at..end]));
            at = end;
        }
        return parts;
    }

    /// <summary>조각을 모은다. 다 모이면 사진을 돌려준다.</summary>
    public sealed class Joiner
    {
        MemoryStream? buf;
        public Image? Add(ClipPart p)
        {
            if ((p.Flags & First) != 0) buf = new MemoryStream();
            if (buf is null || buf.Length + p.Bytes.Length > MaxBytes) { buf = null; return null; }
            buf.Write(p.Bytes);
            if ((p.Flags & Last) == 0) return null;
            var b = buf.ToArray(); buf = null;
            if (b.Length <= 8) return null;
            int w = (int)BinaryPrimitives.ReadUInt32LittleEndian(b), h = (int)BinaryPrimitives.ReadUInt32LittleEndian(b.AsSpan(4));
            if (w <= 0 || h <= 0 || (long)w * h > MaxPixels) return null;
            var raw = new byte[w * h * 4];
            try
            {
                using var z = new DeflateStream(new MemoryStream(b, 8, b.Length - 8), CompressionMode.Decompress);
                if (z.ReadAtLeast(raw, raw.Length, throwOnEndOfStream: false) != raw.Length || z.ReadByte() != -1) return null;
            }
            catch (InvalidDataException) { return null; }
            return new Image(w, h, raw);
        }
    }

    /// <summary>윈도우 클립보드의 그림(CF_DIB)을 읽는다. 모르는 꼴이면 null.</summary>
    public static Image? FromDib(ReadOnlySpan<byte> d)
    {
        if (d.Length < 40) return null;
        int size = BinaryPrimitives.ReadInt32LittleEndian(d), w = BinaryPrimitives.ReadInt32LittleEndian(d[4..]), hh = BinaryPrimitives.ReadInt32LittleEndian(d[8..]);
        int bits = BinaryPrimitives.ReadUInt16LittleEndian(d[14..]), comp = BinaryPrimitives.ReadInt32LittleEndian(d[16..]), used = BinaryPrimitives.ReadInt32LittleEndian(d[32..]);
        var h = Math.Abs((long)hh);
        if (size < 40 || w <= 0 || h == 0 || (long)w * h > MaxPixels || bits is not (24 or 32) || comp is not (0 or 3) || used is < 0 or > 256) return null;
        long from = size + (comp == 3 && size == 40 ? 12 : 0) + used * 4L, stride = ((long)w * bits + 31) / 32 * 4;
        if (from + stride * h > d.Length) return null;
        var o = new byte[w * (int)h * 4];
        int step = bits / 8;
        for (var y = 0; y < h; y++)
        {
            var row = d.Slice((int)(from + stride * (hh > 0 ? h - 1 - y : y)), w * step);     // 높이가 양수면 아래 줄부터 담겨 있다
            var to = o.AsSpan(y * w * 4, w * 4);
            for (var x = 0; x < w; x++) { to[x * 4] = row[x * step]; to[x * 4 + 1] = row[x * step + 1]; to[x * 4 + 2] = row[x * step + 2]; to[x * 4 + 3] = 255; }
        }
        return new Image(w, (int)h, o);
    }

    /// <summary>윈도우 클립보드에 넣을 그림(CF_DIB): 머리말 40바이트 + 아래 줄부터, 한 점 4바이트.</summary>
    public static byte[] ToDib(Image p)
    {
        var d = new byte[40 + p.Bgra.Length];
        BinaryPrimitives.WriteInt32LittleEndian(d, 40); BinaryPrimitives.WriteInt32LittleEndian(d.AsSpan(4), p.W); BinaryPrimitives.WriteInt32LittleEndian(d.AsSpan(8), p.H);
        BinaryPrimitives.WriteUInt16LittleEndian(d.AsSpan(12), 1); BinaryPrimitives.WriteUInt16LittleEndian(d.AsSpan(14), 32);
        BinaryPrimitives.WriteInt32LittleEndian(d.AsSpan(20), p.Bgra.Length);
        for (var y = 0; y < p.H; y++) p.Bgra.AsSpan((p.H - 1 - y) * p.W * 4, p.W * 4).CopyTo(d.AsSpan(40 + y * p.W * 4));
        return d;
    }
}
