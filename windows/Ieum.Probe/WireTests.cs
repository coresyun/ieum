using System.Text.Json;
using Ieum.Core;

namespace Ieum.Probe;

static partial class SelfTest
{
    static JsonElement Vectors(string section) =>
        JsonDocument.Parse(File.ReadAllText("tools/vectors.json")).RootElement.GetProperty(section);

    static byte[] Fill(int n, byte v) { var b = new byte[n]; Array.Fill(b, v); return b; }

    static readonly Displays SampleMac = new(2, 1, 100, [new(0, 0, 2752, 1152, "MONITOR-01"), new(561, 1152, 1680, 1092, "맥 내장 화면")]);
    static readonly Displays SampleWin = new(0, 0, 150, [new(-100, -20, 1080, 1920, "윈도우")]);

    static readonly Dictionary<string, Msg> Samples = new()
    {
        ["ping"] = new Ping(7), ["pong"] = new Pong(0xFFFFFFFF), ["auth"] = new Auth(Fill(64, 9)),
        ["pairOk"] = new PairOk("내 맥북"), ["pairOkEmpty"] = new PairOk(""),
        ["screenInfo"] = new ScreenInfo(1080, 1920),
        ["enter"] = new Enter(65535, 0), ["leave"] = new Leave(), ["mouseMove"] = new MouseMove(1, 258),
        ["button"] = new Button(5, true), ["wheel"] = new Wheel(-120, 0),
        ["key"] = new Key(0x04, true), ["keyUp"] = new Key(0xE0, false),
        ["releaseAll"] = new ReleaseAll(), ["clipText"] = new ClipText("이음 🙂\r\nabc"), ["bye"] = new Bye(4),
        ["displays"] = SampleMac, ["later"] = new Later(0x55), ["shift"] = new Shift(-420), ["place"] = new Place(-648, 0, 648, 1152), ["canPlace"] = new CanPlace(),
        ["canImage"] = new CanImage(), ["clipPart"] = new ClipPart(3, [9, 8, 7]),
        ["canFiles"] = new CanFiles(), ["dragProbe"] = new DragProbe(), ["dragCancel"] = new DragCancel(7),
        ["dragOffer"] = new DragOffer(0xDEADBEEF, [new("기획안.pdf", false), new("사진", true)]),
        ["fileGet"] = new FileGet(7, 258), ["fileTotal"] = new FileTotal(7, 3, 5_000_000_000),
        ["fileItem"] = new FileItem(7, 1, false, 5_000_000_000, 1_766_480_000_123, "하위/a b.txt"), ["fileFolder"] = new FileItem(7, 0, true, 0, -1, ""),
        ["fileData"] = new FileData(7, [1, 2, 3]), ["fileDone"] = new FileDone(7, 1, false), ["fileAck"] = new FileAck(7, 5_000_000_000),
    };

    static void WireTests()
    {
        int n = 0;
        foreach (var v in Vectors("wire").EnumerateArray())
        {
            var name = v.GetProperty("name").GetString()!; var hex = v.GetProperty("hex").GetString()!;
            n++;
            Check(Convert.ToHexStringLower(Wire.Encode(Samples[name])) == hex, "wire encode " + name);
            Check(Convert.ToHexStringLower(Wire.Encode(Wire.Decode(Convert.FromHexString(hex)))) == hex, "wire decode " + name);
            Check(Wire.Decode(Convert.FromHexString(hex)).GetType() == Samples[name].GetType(), "wire type " + name);
        }
        Check(n == Samples.Count, "all wire vectors seen");
        // 사진: 조각으로 나눴다가 모으면 그대로, 윈도우 그림 꼴로 바꿨다가 돌아와도 그대로여야 한다
        var px = new byte[700 * 500 * 4];
        for (var i = 0; i < px.Length; i++) px[i] = (i & 3) == 3 ? (byte)255 : (byte)(i * 31 ^ (i >> 7));
        var pic = new Picture.Image(700, 500, px);
        // 맥이 누른 것과 바이트까지 같아야 서로 풀 수 있다(맥 검사에 같은 값이 있다)
        const string tiny = "020000000200000063646266616563e7e0e4e2e6e1e5e3170000";
        Check(Convert.ToHexStringLower(Picture.Pack(new Picture.Image(2, 2, [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16]))![0].Bytes) == tiny, "picture bytes match mac");
        Check(new Picture.Joiner().Add(new ClipPart(3, Convert.FromHexString(tiny))) is { W: 2, H: 2 } t2 && t2.Bgra[15] == 16, "reads a picture packed by the mac");
        var parts = Picture.Pack(pic)!;
        var joiner = new Picture.Joiner(); Picture.Image? got = null;
        foreach (var p in parts) got = joiner.Add((ClipPart)Wire.Decode(Wire.Encode(p))) ?? got;
        Check(parts.Count > 1 && got is { W: 700, H: 500 } && got.Bgra.AsSpan().SequenceEqual(px), $"picture survives split and join ({parts.Count} parts)");
        var back = Picture.FromDib(Picture.ToDib(pic));
        Check(back is { W: 700, H: 500 } && back.Bgra.AsSpan().SequenceEqual(px), "picture survives the windows bitmap form");
        // 24비트, 위에서부터 담긴 그림(높이가 음수), 줄 끝 채움 2바이트
        byte[] dib24 = [40, 0, 0, 0, 2, 0, 0, 0, 0xFE, 0xFF, 0xFF, 0xFF, 1, 0, 24, 0, .. new byte[24], 1, 2, 3, 4, 5, 6, 0, 0, 7, 8, 9, 10, 11, 12, 0, 0];
        Check(Picture.FromDib(dib24) is { W: 2, H: 2 } top && top.Bgra.AsSpan().SequenceEqual(new byte[] { 1, 2, 3, 255, 4, 5, 6, 255, 7, 8, 9, 255, 10, 11, 12, 255 }), "reads a 24-bit top-down bitmap");
        Check(Picture.FromDib(dib24.AsSpan(0, 50)) is null && Picture.FromDib(new byte[10]) is null, "a cut bitmap is refused");
        Check(new Picture.Joiner().Add(new ClipPart(Picture.Last, [1, 2, 3])) is null, "a last part without a first is dropped");
        Check(new Picture.Joiner().Add(new ClipPart(Picture.First | Picture.Last, Fill(40, 7))) is null, "garbage is not a picture");
        Throws<WireException>("part too long", () => Wire.Decode([0x4F, 1, .. new byte[Picture.Chunk + 1]]));
        Throws<WireException>("empty", () => Wire.Decode([]));
        Throws<WireException>("unknown type", () => Wire.Decode([0x7F]));
        Throws<WireException>("truncated", () => Wire.Decode([0x13, 0x01]));
        Throws<WireException>("trailing bytes", () => Wire.Decode([0x12, 0x00]));
        Throws<WireException>("clip too long", () => Wire.Decode([0x20, .. Fill(Wire.MaxClip + 1, 0x61)]));
        Throws<WireException>("bad utf8", () => Wire.Decode([0x20, 0xFF, 0xFE]));
        var raw = Wire.Encode(SampleMac);
        for (int i = 1; i < raw.Length; i++) Throws<WireException>($"displays cut at {i}", () => Wire.Decode(raw.AsSpan(0, i)));
        var offer = Wire.Encode(Samples["dragOffer"]);
        for (int i = 1; i < offer.Length; i++) Throws<WireException>($"offer cut at {i}", () => Wire.Decode(offer.AsSpan(0, i)));
        Throws<WireException>("offer trailing", () => Wire.Decode([.. offer, 0]));
        Throws<WireException>("offer empty", () => Wire.Decode([0x43, 1, 0, 0, 0, 0, 0]));
        Throws<WireException>("file data too long", () => Wire.Decode([0x49, 1, 0, 0, 0, .. Fill(Wire.FileChunk + 1, 1)]));
        Throws<WireException>("file data empty", () => Wire.Decode([0x49, 1, 0, 0, 0]));
        Throws<WireException>("displays trailing", () => Wire.Decode([.. raw, 0]));
        Throws<WireException>("displays none", () => Wire.Decode([0x40, 0, 0, 100, 0, 0]));
        Check(((Displays)Wire.Decode(raw)).Same(SampleMac), "displays same");
        Check(((Displays)Wire.Decode(Wire.Encode(new Displays(0, 0, 100, [new(0, 0, 1, 1, new string('가', 40))])))).List[0].Name.Length == 20, "long name cut at a letter");
        int boards = 0;
        foreach (var v in Vectors("board").EnumerateArray())
        {
            var h = SampleMac with { Edge = v.GetProperty("edge").GetByte(), Active = v.GetProperty("active").GetByte() };
            var b = Board.Make(h, v.GetProperty("guest").GetBoolean() ? SampleWin : null, "맥", "윈도우", v.GetProperty("linked").GetBoolean(), v.GetProperty("away").GetBoolean(), v.GetProperty("shift").GetDouble(),
                v.TryGetProperty("frame", out var fr) ? (fr[0].GetDouble(), fr[1].GetDouble(), fr[2].GetDouble(), fr[3].GetDouble()) : null);
            static string N(double d) => ((long)Math.Round(d * 10, MidpointRounding.AwayFromZero)).ToString();
            var text = string.Join("|", new[] { N(b.W), N(b.H) }.Concat(b.Boxes.SelectMany(x => new[] { N(x.X), N(x.Y), N(x.W), N(x.H), x.Name, x.Size, x.On ? "1" : "0", x.Linked ? "1" : "0" })));
            Check(text == v.GetProperty("text").GetString(), $"same board as mac: {text} / {v.GetProperty("text").GetString()}");
            boards++;
        }
        Check(boards == 111, "all boards seen");
        Throws<WireException>("name too long", () => Wire.Decode([0x04, .. Fill(256, 0x61)]));
    }
}
