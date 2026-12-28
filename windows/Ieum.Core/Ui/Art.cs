using System.Text;

namespace Ieum.Core.Ui;

public enum Weight { Medium, SemiBold, Bold }

/// <summary>화면에 쓰는 글자와 아이콘의 윤곽선(art.bin). tools/make_art.swift가 만든다.</summary>
public static class Art
{
    sealed record Glyph(float Advance, Shape Shape, float L, float R, float T, float B);

    static readonly Dictionary<int, Glyph> Glyphs = [];
    static readonly Dictionary<string, Shape> Icons = [];

    static Art()
    {
        using var r = new BinaryReader(typeof(Art).Assembly.GetManifestResourceStream("art.bin")!);
        for (int n = r.ReadUInt16(); n > 0; n--) { int key = r.ReadByte() << 16 | r.ReadUInt16(); Glyphs[key] = Read(r); }
        for (int n = r.ReadByte(); n > 0; n--) { var name = Encoding.ASCII.GetString(r.ReadBytes(r.ReadByte())); Icons[name] = Read(r).Shape; }
    }

    static Glyph Read(BinaryReader r)
    {
        float V() => r.ReadInt16() / 1000f;
        var adv = V();
        var s = new Shape();
        float l = 9, t = 9, R = -9, b = -9;
        void See(float x, float y) { l = Math.Min(l, x); R = Math.Max(R, x); t = Math.Min(t, y); b = Math.Max(b, y); }
        for (int n = r.ReadUInt16(); n > 0; n--)
        {
            var op = (char)r.ReadByte();
            float x = V(), y = V();
            if (op == 'M') s.Move(x, y);
            else if (op == 'L') s.Line(x, y);
            else { float c = V(), d = V(), e = V(), f = V(); s.Curve(x, y, c, d, e, f); See(e, f); continue; }
            See(x, y);
        }
        return new(adv, s, l, R, t, b);
    }

    static Glyph Get(char c, Weight w) => Glyphs.TryGetValue((int)w << 16 | c, out var g) ? g
        : throw new InvalidOperationException($"글자 그림이 없음: {c} — tools/make_art.swift를 다시 돌리세요");

    /// <summary>모니터 이름처럼 미리 알 수 없는 글자를 그릴 수 있는지.</summary>
    public static bool Has(string s, Weight w) => s.All(c => Glyphs.ContainsKey((int)w << 16 | c));

    static float Track(float size) => size >= 20 ? -.02f : -.01f;

    public static float Width(string s, float size, Weight w) => s.Sum(c => Get(c, w).Advance + Track(size)) * size;

    /// <summary>왼쪽 끝과 글자 밑선(baseline)을 정해 쓴다. still이면 밑선을 픽셀에 맞춰 또렷하게 한다.</summary>
    public static void Text(this Canvas c, string s, float x, float y, float size, Weight w, uint rgb, float alpha = 1)
    {
        var oy = MathF.Round(c.Y + y * c.Scale);
        y = (oy - c.Y) / c.Scale;
        foreach (var ch in s)
        {
            var g = Get(ch, w);
            c.Fill(g.Shape, rgb, alpha, size, x, y);
            x += (g.Advance + Track(size)) * size;
        }
    }

    /// <summary>실제 글자 모양을 기준으로 (cx, cy)에 상하좌우 가운데를 맞춘다. 세로는 한글·숫자 키로 통일해 줄이 흔들리지 않는다.</summary>
    public static void TextCenter(this Canvas c, string s, float cx, float cy, float size, Weight w, uint rgb, float alpha = 1)
    {
        var tall = Get(char.IsAsciiDigit(s[0]) ? '0' : '가', w);
        float full = Width(s, size, w), left = Get(s[0], w).L * size, last = (Get(s[^1], w).Advance + Track(size) - Get(s[^1], w).R) * size;
        c.Text(s, cx - (left + full - last) / 2, cy - (tall.T + tall.B) / 2 * size, size, w, rgb, alpha);
    }

    /// <summary>글자 키의 가운데가 cy에 오게 왼쪽부터 쓴다.</summary>
    public static void TextMiddle(this Canvas c, string s, float x, float cy, float size, Weight w, uint rgb, float alpha = 1)
    {
        var tall = Get('가', w);
        c.Text(s, x, cy - (tall.T + tall.B) / 2 * size, size, w, rgb, alpha);
    }

    /// <summary>아이콘을 size 크기로 (cx, cy) 가운데에 놓는다.</summary>
    public static void Icon(this Canvas c, string name, float cx, float cy, float size, uint rgb, float alpha = 1)
        => c.Fill(Icons[name], rgb, alpha, size, cx, cy);

    static readonly Dictionary<(string, int), Shape> Turned = [];
    /// <summary>아이콘을 시계 방향으로 90도씩 turn번 돌려 놓는다.</summary>
    public static void Icon(this Canvas c, string name, float cx, float cy, float size, uint rgb, int turn)
    {
        turn &= 3;
        if (!Turned.TryGetValue((name, turn), out var s))
        {
            s = new Shape();
            (float, float) T(float x, float y) { for (int i = 0; i < turn; i++) (x, y) = (-y, x); return (x, y); }
            foreach (var o in Icons[name].Ops)
            {
                var (a, b) = T(o.A, o.B); var (d, e) = T(o.C, o.D); var (f, g) = T(o.E, o.F);
                if (o.Op == 'M') s.Move(a, b); else if (o.Op == 'L') s.Line(a, b); else s.Curve(a, b, d, e, f, g);
            }
            Turned[(name, turn)] = s;
        }
        c.Fill(s, rgb, 1, size, cx, cy);
    }
}
