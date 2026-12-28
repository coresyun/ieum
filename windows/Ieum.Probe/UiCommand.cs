using System.Buffers.Binary;
using System.IO.Compression;
using Ieum.Core;
using Ieum.Core.Ui;

namespace Ieum.Probe;

/// <summary>안내 창을 윈도우 없이 그려 본다: ui --out 폴더 [--scale 2] [--movie]</summary>
static class UiCommand
{
    const uint Desk = 0xFF8FA3B8;

    /// <summary>안내를 처음부터 차례로 밟은 상태들. (이름, 준비, 찍을 때까지의 초)</summary>
    public static (string Name, Action<Guide, double> Do, double Hold)[] Story =>
    [
        ("1_맥에서_누르기", (g, t) => g.Start(t), 1.2),
        ("2_맥_찾음", (g, t) => g.Link(new Waiting(), t), 1.9),
        ("3_숫자_확인", (g, t) => g.ShowCode("194241", t), 2),
        ("4_맥_답_기다림", (g, t) => g.Click(Act.Yes, t), 1.2),
        ("5_연결됨", (g, t) => g.Link(new Connected("mac"), t), 3.3),
        ("6_어디에_있는지", (g, t) => g.Click(Act.Next, t), 5.1),
    ];

    public static Guide NewGuide(bool pairing, bool seen = true) => new(pairing, seen, false, true, true, _ => { });

    public static int Run(string[] a)
    {
        var dir = a[Array.IndexOf(a, "--out") + 1];
        Directory.CreateDirectory(dir);
        var i = Array.IndexOf(a, "--scale");
        var scale = i > 0 ? float.Parse(a[i + 1]) : 2;
        var c = Make(scale);
        if (a.Contains("--movie")) { Movie(c, scale, dir); return 0; }
        if (a.Contains("--wide")) { Wide(c, scale, dir); return 0; }
        if (a.Contains("--card")) { Cards(scale, dir); return 0; }

        var g = NewGuide(true, false);
        var v = new PanelView(g, scale, 9f / 16, false);
        double t = 0;
        foreach (var (name, act, hold) in Story) { act(g, t); Play(v, c, ref t, hold); Png(c, Path.Combine(dir, name + ".png")); }
        void Shot(string name, Guide gg, Action<Guide, double> act, double hold, Board? board = null, Action<PanelView>? poke = null)
        {
            var vv = new PanelView(gg, scale, 9f / 16, false) { Board = board, Edge = name.StartsWith("15") ? (byte)3 : (byte)2 }; double tt = 0;
            gg.Start(0); Play(vv, c, ref tt, .8); act(gg, tt); Play(vv, c, ref tt, hold);
            if (poke is not null) { poke(vv); Play(vv, c, ref tt, 1); }
            Png(c, Path.Combine(dir, name + ".png"));
        }
        Shot("7_다음부터_찾는_중", NewGuide(false), (_, _) => { }, .2);
        Shot("8_다음부터_연결됨", NewGuide(false), (gg, tt) => gg.Link(new Connected("mac"), tt), 1.2);
        Shot("9_못_찾음", NewGuide(false), (gg, tt) => gg.Tick(tt + 10), 1.2);
        Shot("10_아이콘_누름", NewGuide(false), (gg, tt) => { gg.Link(new Connected("mac"), tt); gg.IconClicked(tt); }, 1.2, Sample(2, Displays.None, true));
        Shot("19_윈도우에서_입력", NewGuide(false), (gg, tt) => { gg.Link(new Connected("mac"), tt); gg.IconClicked(tt); }, 1.2, Sample(2, 0, true) is var on ? on with { Boxes = [.. on.Boxes.Select((b, i) => b with { On = i == on.Hosts })] } : null);
        Shot("20_더_보기", NewGuide(false), (gg, tt) => { gg.Link(new Connected("mac"), tt); gg.IconClicked(tt); }, 1.2, Sample(2, Displays.None, true),
            vv => { var at = vv.Pixel(PanelView.Width - 31, 30); vv.MouseDown(at.X, at.Y); vv.MouseUp(at.X, at.Y); });
        Shot("21_주소_입력", NewGuide(true, false), (gg, tt) => { gg.Tick(tt + 60); gg.Click(Act.Address, tt + 60); foreach (var ch in "192.168.123.106") gg.Type(ch, tt + 60); }, 1.2);
        Shot("22_주소_빈칸", NewGuide(true, false), (gg, tt) => { gg.Tick(tt + 60); gg.Click(Act.Address, tt + 60); }, 1.2);
        Shot("11_아이콘_누름_끊김", NewGuide(false), (gg, tt) => gg.IconClicked(tt), 1.2, Sample(2, Displays.None, false));
        Shot("17_짝_없음", NewGuide(true, false), (gg, tt) => gg.MenuClicked(tt), 1.2, Board.Make(null, Win, "맥", "윈도우", false, true));
        Shot("14_맥_모름", NewGuide(false), (gg, tt) => gg.IconClicked(tt), 1.2, Board.Make(null, Win, "맥", "윈도우", false, true));
        Shot("15_위쪽_배치", NewGuide(false), (gg, tt) => { gg.Link(new Connected("mac"), tt); gg.IconClicked(tt); }, 1.2, Sample(3, 0, true));
        Shot("18_맥이_놓은_자리", NewGuide(false), (gg, tt) => { gg.Link(new Connected("mac"), tt); gg.IconClicked(tt); }, 1.2,
            Board.Make(new(2, Displays.None, 100, [new(0, 0, 2752, 1152, "MONITOR-01"), new(561, 1152, 1680, 1092, "맥 내장 화면")]), Win, "맥", "윈도우", true, true, 0, (2752, 0, 648, 1152)));
        Shot("16_모니터_많음", NewGuide(false), (gg, tt) => { gg.Link(new Connected("mac"), tt); gg.IconClicked(tt); }, 1.2,
            Board.Make(new(2, Displays.None, 100, [new(0, 0, 1512, 982, "맥 내장 화면"), new(1512, -200, 2560, 1440, "DELL U2720QM Ultra Long Name"), new(-1080, -400, 1080, 1920, "LG 電子")]),
                new(0, 1, 150, [new(0, 0, 3840, 2160, "윈도우 1"), new(3840, 0, 2160, 3840, "윈도우 2")]), "맥", "윈도우", true, true));
        for (byte e = 0; e <= 4; e++) foreach (var (n, aspect) in new[] { ("세로", 9f / 16), ("가로", 16f / 9) })
        {
            var gg = NewGuide(true, false); double tt = 0;
            var vv = new PanelView(gg, scale, aspect, false) { Edge = e };
            foreach (var (name, act, hold) in Story.Take(5)) { act(gg, tt); Play(vv, c, ref tt, name[0] == '5' ? 2.6 : hold); }
            Png(c, Path.Combine(dir, $"cross_{e}_{(n == "세로" ? "p" : "l")}.png"));
        }
        for (int n = 16; n <= 48; n += n < 24 ? 4 : 8) Png(TrayIcon.Draw(n, 0x1D1D1F), Path.Combine(dir, $"tray_{n}.png"));
        Shot("12_맥_바꾸기", NewGuide(false), (gg, tt) => { gg.Link(new Connected("mac"), tt); gg.Click(Act.Replace, tt); }, 1.2);
        Shot("13_압축_안_풂", new Guide(false, true, false, false, false, _ => { }), (gg, tt) => { gg.Link(new Connected("mac"), tt); gg.IconClicked(tt); }, 1.2);
        return 0;
    }

    /// <summary>흔한 가로형 모니터 구성들.</summary>
    static void Wide(Canvas c, float scale, string dir)
    {
        Core.Monitor air = new(0, 0, 1512, 982, "맥 내장 화면"), fhd = new(0, 0, 1920, 1080, "윈도우");
        (string, float, Displays, Displays)[] all =
        [
            ("1_맥북_FHD", 16 / 9f, new(2, Displays.None, 100, [air]), new(0, 0, 100, [fhd])),
            ("2_맥북_왼쪽_4K_150", 16 / 9f, new(1, 0, 100, [air]), new(0, 0, 150, [new(0, 0, 3840, 2160, "윈도우")])),
            ("3_맥북_위쪽_FHD", 16 / 9f, new(3, 0, 100, [air]), new(0, 0, 100, [fhd])),
            ("4_모니터2_윈도우2", 16 / 9f, new(2, Displays.None, 100, [new(0, 0, 2560, 1440, "DELL U2720Q"), new(524, 1440, 1512, 982, "맥 내장 화면")]),
                new(0, 1, 100, [new(0, 0, 1920, 1080, "윈도우 1"), new(1920, 0, 1920, 1080, "윈도우 2")])),
            ("7_노트북_16대10", 16 / 10f, new(2, Displays.None, 100, [air]), new(0, 0, 125, [new(0, 0, 1920, 1200, "윈도우")])),
            ("8_울트라와이드_32대9", 32 / 9f, new(2, Displays.None, 100, [air]), new(0, 0, 100, [new(0, 0, 5120, 1440, "윈도우")])),
            ("9_옛_모니터_5대4", 5 / 4f, new(2, Displays.None, 100, [air]), new(0, 0, 100, [new(0, 0, 1280, 1024, "윈도우")])),
            ("5_와이드", 3440 / 1440f, new(2, Displays.None, 100, [air]), new(0, 0, 100, [new(0, 0, 3440, 1440, "윈도우")])),
            ("6_맥모니터2_나란히", 16 / 9f, new(2, 0, 100, [new(0, 0, 1920, 1080, "LG HDR 4K"), new(1920, 0, 1920, 1080, "LG HDR 4K")]), new(0, 0, 100, [fhd])),
        ];
        foreach (var (name, aspect, mac, win) in all)
        {
            var g = NewGuide(false); double t = 0;
            var v = new PanelView(g, scale, aspect, false) { Board = Board.Make(mac, win, "맥", "윈도우", true, true), Edge = mac.Edge };
            g.Start(0); Play(v, c, ref t, .8); g.Link(new Connected("mac"), t); g.IconClicked(t); Play(v, c, ref t, 1.2);
            Png(c, Path.Combine(dir, name + ".png"));
        }
        // 처음 안내의 그림도 가로형 윈도우로
        var f = NewGuide(true, false); double u = 0;
        var w = new PanelView(f, scale, 16 / 9f, false);
        foreach (var (name, act, hold) in Story) { act(f, u); Play(w, c, ref u, hold); if (name[0] is '1' or '5' or '6') Png(c, Path.Combine(dir, "g" + name[0] + ".png")); }
    }

    /// <summary>복사 알림의 세 모습과 끌고 있을 때의 그림.</summary>
    static void Cards(float scale, string dir)
    {
        var (w, h) = CardView.PixelSize(scale);
        (string, CopyState)[] all =
        [
            ("card_1_복사하는_중", new(CopyPhase.Busy, 3, 248 << 20, 96 << 20, CopyFailure.None)),
            ("card_2_복사했어요", new(CopyPhase.Done, 3, 248 << 20, 248 << 20, CopyFailure.None)),
            ("card_3_멈췄어요", new(CopyPhase.Failed, 3, 248 << 20, 96 << 20, CopyFailure.Lost)),
            ("card_4_준비", new(CopyPhase.Busy, 0, 0, 0, CopyFailure.None)),
            ("card_5_큰_파일", new(CopyPhase.Busy, 1284, 5_300_000_000, 1_200_000_000, CopyFailure.None)),
        ];
        foreach (var (name, s) in all)
        {
            var c = new Canvas(w, h); var v = new CardView(scale, true);
            v.Set(new(CopyPhase.Busy, s.Files, s.Total, 0, CopyFailure.None), 0); v.Tick(1.1); v.Set(s, 1.2); v.Frame(c, 1.3);
            Png(c, Path.Combine(dir, name + ".png"));
        }
        Png(CardView.DragImage(scale), Path.Combine(dir, "drag_image.png"));
    }

    public static readonly Displays Win = new(0, 0, 100, [new(0, 0, 1080, 1920, "윈도우")]);
    /// <summary>실제로 쓰는 배치: 와이드 모니터 아래에 맥 화면, 옆에 세로형 윈도우.</summary>
    public static Board Sample(byte edge, byte active, bool linked)
        => Board.Make(new(edge, active, 100, [new(0, 0, 2752, 1152, "MONITOR-01"), new(561, 1152, 1680, 1092, "맥 내장 화면")]), Win, "맥", "윈도우", linked, true);

    public static Canvas Make(float scale) { var (w, h) = PanelView.PixelSize(scale); return new(w, h); }

    public static void Play(PanelView v, Canvas c, ref double t, double sec) { for (var end = t + sec; t < end; t += 1 / 60.0) v.Frame(c, t); }

    /// <summary>처음 실행부터 끝까지를 바탕화면 색 위에 60장/초로 이어 표준 출력으로 내보낸다.</summary>
    static void Movie(Canvas c, float scale, string dir)
    {
        var g = NewGuide(true, false);
        var v = new PanelView(g, scale, 9f / 16, false);
        using var o = File.Create(Path.Combine(dir, "movie.bgra"));
        var row = new byte[c.Px.Length * 4];
        double t = 0;
        void Go(double sec)
        {
            for (var end = t + sec; t < end; t += 1 / 60.0)
            {
                v.Frame(c, t);
                for (int i = 0; i < c.Px.Length; i++) BinaryPrimitives.WriteUInt32LittleEndian(row.AsSpan(i * 4), Over(c.Px[i]));
                o.Write(row);
            }
        }
        void Press(float x, float y, Act act)
        {
            int px = (int)((PanelView.Room + x) * scale), py = (int)((PanelView.Room + PanelView.MaxHeight - y) * scale);
            v.MouseDown(px, py); Go(.14);
            if (v.MouseUp(px, py) != act) throw new InvalidOperationException($"{act}가 눌리지 않음");
            g.Click(act, t);
        }
        Go(.3); g.Start(t); Go(1.6); g.Link(new Waiting(), t); Go(3.2);
        g.ShowCode("194241", t); Go(1.9); Press(260, 48, Act.Yes); Go(1.3);
        g.Link(new Connected("mac"), t); Go(3.9); Press(174, 48, Act.Next); Go(5.2);
        Press(174, 48, Act.Done); Go(.8);
        // 상태판: 마우스가 윈도우 → 맥 모니터 → 맥 내장 화면으로 옮겨 가고, 끊겼다가 다시 이어진다
        v.Board = Sample(2, Displays.None, true); g.IconClicked(t); Go(1.8);
        v.Board = Sample(2, 0, true); Go(1.2); v.Board = Sample(2, 1, true); Go(1.2);
        g.Link(new Disconnected("x"), t); v.Board = Sample(2, 1, false); Go(1.6);
        g.Link(new Connected("mac"), t); v.Board = Sample(2, Displays.None, true); Go(1.6);
        g.IconClicked(t); Go(.7);
        Console.WriteLine($"{c.W}x{c.H} {t:0.0}초");
    }

    static uint Over(uint p)
    {
        uint n = 255 - (p >> 24), r = 0xFF000000;
        for (int s = 0; s < 24; s += 8) r |= Math.Min(255, (p >> s & 255) + (Desk >> s & 255) * n / 255) << s;
        return r;
    }

    static void Png(Canvas c, string file)
    {
        using var f = File.Create(file);
        f.Write([0x89, 0x50, 0x4E, 0x47, 13, 10, 26, 10]);
        var head = new byte[13];
        BinaryPrimitives.WriteInt32BigEndian(head, c.W); BinaryPrimitives.WriteInt32BigEndian(head.AsSpan(4), c.H);
        head[8] = 8; head[9] = 2;
        Chunk("IHDR"u8, head);
        using var m = new MemoryStream();
        using (var z = new ZLibStream(m, CompressionLevel.Fastest, true))
            for (int y = 0; y < c.H; y++)
            {
                z.WriteByte(0);
                for (int x = 0; x < c.W; x++) { var p = Over(c.Px[y * c.W + x]); z.Write([(byte)(p >> 16), (byte)(p >> 8), (byte)p]); }
            }
        Chunk("IDAT"u8, m.ToArray());
        Chunk("IEND"u8, []);

        void Chunk(ReadOnlySpan<byte> type, byte[] data)
        {
            byte[] body = [.. type, .. data], n = new byte[4];
            BinaryPrimitives.WriteInt32BigEndian(n, data.Length); f.Write(n); f.Write(body);
            uint crc = ~0u;
            foreach (var b in body) { crc ^= b; for (int k = 0; k < 8; k++) crc = (crc & 1) != 0 ? crc >> 1 ^ 0xEDB88320 : crc >> 1; }
            BinaryPrimitives.WriteUInt32BigEndian(n, ~crc); f.Write(n);
        }
    }
}
