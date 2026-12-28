using System.Buffers.Binary;
using System.Text;

namespace Ieum.Core;

public sealed class WireException(string message) : Exception(message);

public abstract record Msg;
public sealed record Ping(uint Seq) : Msg;
public sealed record Pong(uint Seq) : Msg;
public sealed record Auth(byte[] Signature) : Msg;
public sealed record PairOk(string Name) : Msg;
public sealed record ScreenInfo(int Width, int Height) : Msg;
public sealed record Enter(ushort X, ushort Y) : Msg;
public sealed record Leave : Msg;
public sealed record MouseMove(ushort X, ushort Y) : Msg;
public sealed record Button(byte Id, bool Down) : Msg;
public sealed record Wheel(short Dy, short Dx) : Msg;
public sealed record Key(ushort Usage, bool Down) : Msg;
public sealed record ReleaseAll : Msg;
public sealed record ClipText(string Text) : Msg;
public sealed record Bye(byte Reason) : Msg;
/// <summary>맥에서 윈도우를 가운데에서 옆으로 밀어 놓은 거리(맥 좌표). 0이면 가운데.</summary>
public sealed record Shift(int Value) : Msg;
/// <summary>윈도우 화면 전체를 놓은 자리와 크기(맥 좌표). CanPlace를 보낸 상대에게만 온다.</summary>
public sealed record Place(int X, int Y, int W, int H) : Msg;
/// <summary>Place를 알아듣는 앱임.</summary>
public sealed record CanPlace : Msg;
/// <summary>끌고 있는 파일이나 폴더 하나.</summary>
public readonly record struct DragItem(string Name, bool Dir);
/// <summary>파일을 주고받는 소식.</summary>
public abstract record FileMsg : Msg;
/// <summary>파일을 주고받을 수 있는 앱임.</summary>
public sealed record CanFiles : FileMsg;
/// <summary>이 파일들을 끌고 넘어간다. 내용은 놓은 뒤에 보낸다. Id는 보내는 쪽이 정한다.</summary>
public sealed record DragOffer(uint Id, DragItem[] Items) : FileMsg;
/// <summary>버튼을 누른 채 화면 끝에 닿음. 파일을 끌고 있으면 DragOffer로 답한다.</summary>
public sealed record DragProbe : FileMsg;
public sealed record DragCancel(uint Id) : FileMsg;
/// <summary>놓았으니 이 항목을 보내 달라.</summary>
public sealed record FileGet(uint Id, ushort Item) : FileMsg;
public sealed record FileTotal(uint Id, uint Files, ulong Bytes) : FileMsg;
/// <summary>파일이나 폴더 하나의 시작. Path는 끌던 항목 안에서의 자리(그 항목 자신이면 빈 글자), Time은 고친 때(1970년부터 밀리초).</summary>
public sealed record FileItem(uint Id, ushort Item, bool Dir, ulong Size, long Time, string Path) : FileMsg;
public sealed record FileData(uint Id, byte[] Bytes) : FileMsg;
public sealed record FileDone(uint Id, ushort Item, bool Ok) : FileMsg;
/// <summary>지금까지 저장한 바이트.</summary>
public sealed record FileAck(uint Id, ulong Bytes) : FileMsg;
/// <summary>더 새로운 앱이 보낸, 몰라도 되는 소식. 연결을 끊지 않고 넘긴다.</summary>
/// <summary>클립보드 사진을 주고받을 수 있다(1.2.1부터). 이 소식을 보낸 상대에게만 ClipPart를 보낸다.</summary>
public sealed record CanImage : Msg;
/// <summary>클립보드 사진의 조각(Picture 참고).</summary>
public sealed record ClipPart(byte Flags, byte[] Bytes) : Msg;
public sealed record Later(byte Type) : Msg;

/// <summary>두 컴퓨터가 주고받는 메시지. 첫 바이트가 종류, 나머지는 리틀 엔디언.</summary>
public static class Wire
{
    public const byte Version = 1;
    public const int MaxFrame = 1_048_640;
    public const int MaxClip = 1_048_576;
    public const int MaxName = 255;
    /// <summary>파일은 이만큼씩 잘라 보내고, 받았다는 답 없이 FileWindow까지만 앞서 보낸다(마우스가 밀리지 않게).</summary>
    public const int FileChunk = 65_536, FileWindow = 524_288, MaxPath = 4_096;
    static readonly UTF8Encoding Utf8 = new(false, throwOnInvalidBytes: true);

    public static byte[] Encode(Msg m) => m switch
    {
        Ping p => U32(0x01, p.Seq),
        Pong p => U32(0x02, p.Seq),
        Auth a => [0x03, .. a.Signature],
        PairOk p => [0x04, .. Encoding.UTF8.GetBytes(p.Name)],
        ScreenInfo s => [.. U32(0x10, (uint)s.Width), .. U32(0, (uint)s.Height).AsSpan(1)],
        Enter e => U16x2(0x11, e.X, e.Y),
        Leave => [0x12],
        MouseMove v => U16x2(0x13, v.X, v.Y),
        Button b => [0x14, b.Id, B(b.Down)],
        Wheel w => U16x2(0x15, (ushort)w.Dy, (ushort)w.Dx),
        Key k => [0x16, (byte)k.Usage, (byte)(k.Usage >> 8), B(k.Down)],
        ReleaseAll => [0x17],
        ClipText c => [0x20, .. Encoding.UTF8.GetBytes(c.Text)],
        Bye b => [0x30, b.Reason],
        Displays d => Pack(d),
        Shift s => U32(0x41, (uint)s.Value),
        CanFiles => [0x42, 1],
        DragOffer o => PackOffer(o),
        DragProbe => [0x44],
        DragCancel c => U32(0x45, c.Id),
        FileGet g => [.. U32(0x46, g.Id), .. L16(g.Item)],
        FileTotal t => [.. U32(0x47, t.Id), .. U32(0, t.Files).AsSpan(1), .. L64(t.Bytes)],
        FileItem f => [.. U32(0x48, f.Id), .. L16(f.Item), B(f.Dir), .. L64(f.Size), .. L64((ulong)f.Time), .. Encoding.UTF8.GetBytes(f.Path)],
        FileData d => [.. U32(0x49, d.Id), .. d.Bytes],
        FileDone d => [.. U32(0x4A, d.Id), .. L16(d.Item), B(!d.Ok)],
        FileAck a => [.. U32(0x4B, a.Id), .. L64(a.Bytes)],
        Place p => [.. U32(0x4C, (uint)p.X), .. U32(0, (uint)p.Y).AsSpan(1), .. U32(0, (uint)p.W).AsSpan(1), .. U32(0, (uint)p.H).AsSpan(1)],
        CanPlace => [0x4D, 1],
        CanImage => [0x4E, 1],
        ClipPart p => [0x4F, p.Flags, .. p.Bytes],
        Later l => [l.Type],
        _ => throw new WireException("모르는 메시지"),
    };

    public static Msg Decode(ReadOnlySpan<byte> d)
    {
        if (d.IsEmpty) throw new WireException("빈 메시지");
        var b = d[1..];
        switch (d[0])
        {
            case 0x01: Need(b, 4); return new Ping(R32(b));
            case 0x02: Need(b, 4); return new Pong(R32(b));
            case 0x03: Need(b, 64); return new Auth(b.ToArray());
            case 0x04: return new PairOk(Text(b, MaxName));
            case 0x10: Need(b, 8); return new ScreenInfo((int)R32(b), (int)R32(b[4..]));
            case 0x11: Need(b, 4); return new Enter(R16(b), R16(b[2..]));
            case 0x12: Need(b, 0); return new Leave();
            case 0x13: Need(b, 4); return new MouseMove(R16(b), R16(b[2..]));
            case 0x14: Need(b, 2); return new Button(b[0], b[1] != 0);
            case 0x15: Need(b, 4); return new Wheel((short)R16(b), (short)R16(b[2..]));
            case 0x16: Need(b, 3); return new Key(R16(b), b[2] != 0);
            case 0x17: Need(b, 0); return new ReleaseAll();
            case 0x20: return new ClipText(Text(b, MaxClip));
            case 0x30: Need(b, 1); return new Bye(b[0]);
            case 0x40: return Unpack(b);
            case 0x41: Need(b, 4); return new Shift((int)R32(b));
            case 0x42: if (b.IsEmpty) throw new WireException("잘림"); return new CanFiles();
            case 0x43: return UnpackOffer(b);
            case 0x44: Need(b, 0); return new DragProbe();
            case 0x45: Need(b, 4); return new DragCancel(R32(b));
            case 0x46: Need(b, 6); return new FileGet(R32(b), R16(b[4..]));
            case 0x47: Need(b, 16); return new FileTotal(R32(b), R32(b[4..]), R64(b[8..]));
            case 0x48:
                if (b.Length < 23) throw new WireException("파일 정보가 잘림");
                return new FileItem(R32(b), R16(b[4..]), b[6] != 0, R64(b[7..]), (long)R64(b[15..]), Text(b[23..], MaxPath));
            case 0x49:
                if (b.Length is <= 4 or > 4 + FileChunk) throw new WireException("파일 조각의 길이가 이상함");
                return new FileData(R32(b), b[4..].ToArray());
            case 0x4A: Need(b, 7); return new FileDone(R32(b), R16(b[4..]), b[6] == 0);
            case 0x4B: Need(b, 12); return new FileAck(R32(b), R64(b[4..]));
            case 0x4C: Need(b, 16); return new Place((int)R32(b), (int)R32(b[4..]), (int)R32(b[8..]), (int)R32(b[12..]));
            case 0x4D: if (b.IsEmpty) throw new WireException("잘림"); return new CanPlace();
            case 0x4E: if (b.IsEmpty) throw new WireException("잘림"); return new CanImage();
            case 0x4F:
                if (b.Length is <= 1 or > 1 + Picture.Chunk) throw new WireException("사진 조각의 길이가 이상함");
                return new ClipPart(b[0], b[1..].ToArray());
            case >= 0x50 and <= 0x6F: return new Later(d[0]);
            default: throw new WireException($"모르는 종류 0x{d[0]:x2}");
        }
    }

    static byte[] PackOffer(DragOffer d)
    {
        var o = new List<byte>(U32(0x43, d.Id));
        o.AddRange(L16((ushort)d.Items.Length));
        foreach (var i in d.Items) { var n = Encoding.UTF8.GetBytes(i.Name); o.Add(B(i.Dir)); o.AddRange(L16((ushort)n.Length)); o.AddRange(n); }
        return [.. o];
    }

    static DragOffer UnpackOffer(ReadOnlySpan<byte> b)
    {
        if (b.Length < 6 || R16(b[4..]) == 0) throw new WireException("끌기 정보가 잘림");
        var items = new DragItem[R16(b[4..])];
        var at = 6;
        for (int i = 0; i < items.Length; i++)
        {
            if (b.Length < at + 3 || b.Length < at + 3 + R16(b[(at + 1)..])) throw new WireException("끌기 정보가 잘림");
            var n = R16(b[(at + 1)..]);
            items[i] = new(Text(b.Slice(at + 3, n), n), b[at] != 0);
            at += 3 + n;
        }
        if (at != b.Length) throw new WireException("끌기 정보 뒤에 남는 값");
        return new(R32(b), items);
    }

    static byte[] Pack(Displays d)
    {
        var list = d.List.Take(Displays.MaxCount).ToArray();
        var o = new List<byte> { 0x40, d.Edge, d.Active, (byte)d.Scale, (byte)(d.Scale >> 8), (byte)list.Length };
        foreach (var m in list)
        {
            foreach (var v in new[] { m.X, m.Y, m.W, m.H }) o.AddRange(U32(0, (uint)v)[1..]);
            var name = m.Name;
            while (Encoding.UTF8.GetByteCount(name) > Displays.MaxName) name = name[..^(char.IsLowSurrogate(name[^1]) ? 2 : 1)];
            var n = Encoding.UTF8.GetBytes(name);
            o.Add((byte)n.Length); o.AddRange(n);
        }
        return [.. o];
    }

    static Displays Unpack(ReadOnlySpan<byte> b)
    {
        if (b.Length < 5) throw new WireException("모니터 정보가 잘림");
        if (b[4] is 0 or > Displays.MaxCount) throw new WireException("모니터 수가 이상함");
        var list = new Monitor[b[4]];
        var at = 5;
        for (int i = 0; i < list.Length; i++)
        {
            if (b.Length < at + 17 || b.Length < at + 17 + b[at + 16]) throw new WireException("모니터 정보가 잘림");
            int x = (int)R32(b[at..]), y = (int)R32(b[(at + 4)..]), w = (int)R32(b[(at + 8)..]), h = (int)R32(b[(at + 12)..]), n = b[at + 16];
            if (w is < 1 or > 100_000 || h is < 1 or > 100_000 || x is < -1_000_000 or > 1_000_000 || y is < -1_000_000 or > 1_000_000) throw new WireException("모니터 크기가 이상함");
            list[i] = new(x, y, w, h, Text(b.Slice(at + 17, n), 255));
            at += 17 + n;
        }
        if (at != b.Length) throw new WireException("모니터 정보 뒤에 남는 값");
        return new(b[0], b[1], R16(b[2..]), list);
    }

    static byte B(bool v) => v ? (byte)1 : (byte)0;
    static ushort R16(ReadOnlySpan<byte> b) => BinaryPrimitives.ReadUInt16LittleEndian(b);
    static ulong R64(ReadOnlySpan<byte> b) => BinaryPrimitives.ReadUInt64LittleEndian(b);
    static byte[] L16(ushort v) => [(byte)v, (byte)(v >> 8)];
    static byte[] L64(ulong v) { var r = new byte[8]; BinaryPrimitives.WriteUInt64LittleEndian(r, v); return r; }
    static uint R32(ReadOnlySpan<byte> b) => BinaryPrimitives.ReadUInt32LittleEndian(b);

    static byte[] U32(byte type, uint v)
    {
        var r = new byte[5]; r[0] = type;
        BinaryPrimitives.WriteUInt32LittleEndian(r.AsSpan(1), v);
        return r;
    }

    static byte[] U16x2(byte type, ushort a, ushort b) => [type, (byte)a, (byte)(a >> 8), (byte)b, (byte)(b >> 8)];

    static void Need(ReadOnlySpan<byte> b, int n)
    {
        if (b.Length != n) throw new WireException($"길이가 맞지 않음({b.Length}/{n})");
    }

    static string Text(ReadOnlySpan<byte> b, int max)
    {
        if (b.Length > max) throw new WireException("글자가 너무 김");
        try { return Utf8.GetString(b); }
        catch (DecoderFallbackException) { throw new WireException("글자 형식이 잘못됨"); }
    }
}
