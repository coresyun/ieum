using System.Runtime.CompilerServices;

namespace Ieum.Core.Ui;

/// <summary>직선과 곡선으로 된 모양. 좌표는 화면 배율을 곱하기 전 값.</summary>
public sealed class Shape
{
    internal readonly List<(char Op, float A, float B, float C, float D, float E, float F)> Ops = [];
    public Shape Move(float x, float y) { Ops.Add(('M', x, y, 0, 0, 0, 0)); return this; }
    public Shape Line(float x, float y) { Ops.Add(('L', x, y, 0, 0, 0, 0)); return this; }
    public Shape Curve(float a, float b, float c, float d, float e, float f) { Ops.Add(('C', a, b, c, d, e, f)); return this; }

    /// <summary>애플식으로 곡률이 이어지는 둥근 모서리. 짧은 변에는 보통 원호를 쓴다.</summary>
    public static Shape Round(float x, float y, float w, float h, float r) => Round(x, y, w, h, r, r);
    public static Shape Round(float x, float y, float w, float h, float top, float bottom)
    {
        var s = new Shape();
        float R = x + w, B = y + h;
        Corner(s, x, y, 1, 0, 0, 1, top, w, h, true);
        Corner(s, R, y, 0, 1, -1, 0, top, w, h, false);
        Corner(s, R, B, -1, 0, 0, -1, bottom, w, h, false);
        Corner(s, x, B, 0, -1, 1, 0, bottom, w, h, false);
        return s;
    }

    // (ux,uy)는 모서리에서 나가는 변, (vx,vy)는 들어오는 변의 방향
    static void Corner(Shape s, float cx, float cy, float ux, float uy, float vx, float vy, float r, float w, float h, bool first)
    {
        (float, float) P(float u, float v) => (cx + (ux * u + vx * v) * r, cy + (uy * u + vy * v) * r);
        void Go((float X, float Y) p) { if (first) s.Move(p.X, p.Y); else s.Line(p.X, p.Y); }
        void Bend((float X, float Y) a, (float X, float Y) b, (float X, float Y) c) => s.Curve(a.X, a.Y, b.X, b.Y, c.X, c.Y);
        if (r <= 0) { Go((cx, cy)); return; }
        if (Math.Min(w, h) < 3.06f * r) { const float k = .4477f; Go(P(0, 1)); Bend(P(0, k), P(k, 0), P(1, 0)); return; }
        Go(P(0, 1.52866f));
        Bend(P(0, 1.08849f), P(0, .86841f), P(.07491f, .63149f));
        Bend(P(.16906f, .37282f), P(.37282f, .16906f), P(.63149f, .07491f));
        Bend(P(.86841f, 0), P(1.08849f, 0), P(1.52866f, 0));
    }

    public static Shape Oval(float cx, float cy, float r) => Round(cx - r, cy - r, r * 2, r * 2, r);
}

/// <summary>외부 도구 없이 그리는 그림판. 맥과 윈도우에서 같은 픽셀이 나온다. 픽셀은 투명도를 미리 곱한 0xAARRGGBB.</summary>
public sealed class Canvas(int width, int height)
{
    public readonly int W = width, H = height;
    public readonly uint[] Px = new uint[width * height];
    public float Scale = 1, X, Y, Alpha = 1;
    (int L, int T, int R, int B) clip = (0, 0, width, height);
    float[] acc = [];
    readonly List<(float X, float Y)> pts = [];
    readonly List<int> starts = [];

    public void Clear() { Array.Clear(Px); Scale = 1; X = Y = 0; Alpha = 1; clip = (0, 0, W, H); }

    public readonly struct State(Canvas c) : IDisposable
    {
        readonly float s = c.Scale, x = c.X, y = c.Y, a = c.Alpha;
        readonly (int, int, int, int) k = c.clip;
        public void Dispose() { c.Scale = s; c.X = x; c.Y = y; c.Alpha = a; c.clip = k; }
    }
    public State Save() => new(this);

    /// <summary>묶음 투명도: 끝날 때 그 사이에 그린 것 전체를 한 장처럼 흐리게 한다(겹친 아래 색이 비치지 않는다).</summary>
    public Group Fade(float alpha) => new(this, alpha);
    public readonly struct Group : IDisposable
    {
        readonly Canvas c; readonly State state; readonly uint[]? back; readonly float alpha;
        internal Group(Canvas c, float alpha)
        {
            this.c = c; this.alpha = alpha; state = c.Save();
            if (alpha >= 1) return;
            back = System.Buffers.ArrayPool<uint>.Shared.Rent(c.Px.Length);
            c.Px.CopyTo(back, 0);
        }
        public void Dispose()
        {
            state.Dispose();
            if (back is null) return;
            Mix(c.Px, back, alpha);
            System.Buffers.ArrayPool<uint>.Shared.Return(back);
        }
    }

    [MethodImpl(MethodImplOptions.AggressiveOptimization)]
    static void Mix(uint[] px, uint[] back, float alpha)
    {
        uint q = (uint)(Math.Clamp(alpha, 0, 1) * 256), n = 256 - q;
        for (int i = 0; i < px.Length; i++)
        {
            uint a = px[i], b = back[i];
            if (a != b) px[i] = Blend(a, b, q, n);
        }
    }
    static uint Blend(uint a, uint b, uint q, uint n)
        => ((a >> 8 & 0xFF00FF) * q + (b >> 8 & 0xFF00FF) * n) & 0xFF00FF00 | (((a & 0xFF00FF) * q + (b & 0xFF00FF) * n) >> 8 & 0xFF00FF);

    /// <summary>그림 전체를 흐리게 한다.</summary>
    public void Dim(float alpha)
    {
        if (alpha >= 1) return;
        var q = (uint)(Math.Max(0, alpha) * 256);
        for (int i = 0; i < Px.Length; i++) if (Px[i] != 0) Px[i] = Blend(Px[i], 0, q, 0);
    }

    /// <summary>전에 찍어 둔 그림에서 꽉 찬 픽셀만 지금 그림 위에 겹친다.</summary>
    public void Overlay(uint[] shot, float alpha)
    {
        uint q = (uint)(Math.Clamp(alpha, 0, 1) * 256), n = 256 - q;
        for (int i = 0; i < Px.Length; i++) if (shot[i] >> 24 == 255 && Px[i] >> 24 == 255) Px[i] = Blend(shot[i], Px[i], q, n);
    }

    public void Offset(float dx, float dy) { X += dx * Scale; Y += dy * Scale; }
    public void ScaleAt(float cx, float cy, float s) { X += cx * Scale * (1 - s); Y += cy * Scale * (1 - s); Scale *= s; }
    public void ClipTo(float x, float y, float w, float h) => clip = (
        Math.Max(clip.L, (int)MathF.Round(X + x * Scale)), Math.Max(clip.T, (int)MathF.Round(Y + y * Scale)),
        Math.Min(clip.R, (int)MathF.Round(X + (x + w) * Scale)), Math.Min(clip.B, (int)MathF.Round(Y + (y + h) * Scale)));

    public void Fill(Shape s, uint rgb, float alpha = 1) => Fill(s, rgb, alpha, 1, 0, 0);

    /// <summary>모양을 k배로 키워 (dx, dy)에 놓고 칠한다.</summary>
    public void Fill(Shape s, uint rgb, float alpha, float k, float dx, float dy)
    {
        if (alpha * Alpha <= .002f) return;
        pts.Clear(); starts.Clear();
        float f = k * Scale, ox = X + dx * Scale, oy = Y + dy * Scale;
        foreach (var o in s.Ops)
            switch (o.Op)
            {
                case 'M': starts.Add(pts.Count); pts.Add((ox + o.A * f, oy + o.B * f)); break;
                case 'L': pts.Add((ox + o.A * f, oy + o.B * f)); break;
                default: Bend(ox + o.A * f, oy + o.B * f, ox + o.C * f, oy + o.D * f, ox + o.E * f, oy + o.F * f); break;
            }
        Paint(rgb, alpha * Alpha);
    }

    void Bend(float x1, float y1, float x2, float y2, float x3, float y3)
    {
        var (x0, y0) = pts[^1];
        var len = MathF.Abs(x1 - x0) + MathF.Abs(y1 - y0) + MathF.Abs(x2 - x1) + MathF.Abs(y2 - y1) + MathF.Abs(x3 - x2) + MathF.Abs(y3 - y2);
        int n = Math.Clamp((int)(MathF.Sqrt(len) * 1.6f) + 1, 2, 40);
        for (int i = 1; i <= n; i++)
        {
            float t = (float)i / n, u = 1 - t, a = u * u * u, b = 3 * u * u * t, c = 3 * u * t * t, d = t * t * t;
            pts.Add((a * x0 + b * x1 + c * x2 + d * x3, a * y0 + b * y1 + c * y2 + d * y3));
        }
    }

    /// <summary>점들을 잇는 끝이 둥근 선.</summary>
    public void Stroke(ReadOnlySpan<(float X, float Y)> line, float width, uint rgb, float alpha = 1)
    {
        pts.Clear(); starts.Clear();
        float r = width * Scale / 2;
        for (int i = 0; i + 1 < line.Length; i++)
        {
            float ax = X + line[i].X * Scale, ay = Y + line[i].Y * Scale, bx = X + line[i + 1].X * Scale, by = Y + line[i + 1].Y * Scale;
            var ang = MathF.Atan2(by - ay, bx - ax);
            starts.Add(pts.Count);
            for (int k = 0; k <= 12; k++) { var t = ang + MathF.PI / 2 + MathF.PI * k / 12; pts.Add((ax + r * MathF.Cos(t), ay + r * MathF.Sin(t))); }
            for (int k = 0; k <= 12; k++) { var t = ang - MathF.PI / 2 + MathF.PI * k / 12; pts.Add((bx + r * MathF.Cos(t), by + r * MathF.Sin(t))); }
        }
        Paint(rgb, alpha * Alpha);
    }

    public void Arc(float cx, float cy, float r, float from, float sweep, float width, uint rgb, float alpha = 1)
    {
        var p = new (float, float)[33];
        for (int i = 0; i < p.Length; i++) { var t = from + sweep * i / (p.Length - 1); p[i] = (cx + r * MathF.Cos(t), cy + r * MathF.Sin(t)); }
        Stroke(p, width, rgb, alpha);
    }

    [MethodImpl(MethodImplOptions.AggressiveOptimization)]
    void Paint(uint rgb, float alpha)
    {
        if (pts.Count == 0) return;
        float minX = float.MaxValue, minY = minX, maxX = float.MinValue, maxY = maxX;
        foreach (var (x, y) in pts) { minX = Math.Min(minX, x); maxX = Math.Max(maxX, x); minY = Math.Min(minY, y); maxY = Math.Max(maxY, y); }
        int l = Math.Max(clip.L, (int)MathF.Floor(minX)), t = Math.Max(clip.T, (int)MathF.Floor(minY));
        int r = Math.Min(clip.R, (int)MathF.Ceiling(maxX)), b = Math.Min(clip.B, (int)MathF.Ceiling(maxY));
        if (r <= l || b <= t) return;
        int w = r - l, h = b - t, stride = w + 2;
        if (acc.Length < stride * h) acc = new float[stride * h];
        for (int s = 0; s < starts.Count; s++)
        {
            int from = starts[s], to = s + 1 < starts.Count ? starts[s + 1] : pts.Count;
            for (int i = from; i < to; i++)
            {
                var (ax, ay) = pts[i]; var (bx, by) = pts[i + 1 < to ? i + 1 : from];
                Edge(ax - l, ay - t, bx - l, by - t, w, h, stride);
            }
        }
        uint cr = rgb >> 16 & 255, cg = rgb >> 8 & 255, cb = rgb & 255;
        for (int y = 0; y < h; y++)
        {
            float sum = 0;
            int a = y * stride, d = (y + t) * W + l;
            var row = acc.AsSpan(a, w);
            for (int x = 0; x < w;)
            {
                sum += row[x];
                var q = (uint)(Math.Min(MathF.Abs(sum), 1) * alpha * 256 + .5f);
                // 덮은 정도가 같은 구간은 한꺼번에 칠한다
                int run = x + 1 < w && row[x + 1] == 0 ? row[(x + 1)..].IndexOfAnyExcept(0f) : 0;
                var span = Px.AsSpan(d + x, run < 0 ? w - x : run + 1);
                x += span.Length;
                if (q == 0) continue;
                if (q >= 256) { span.Fill(0xFF000000 | rgb); continue; }
                uint n = 256 - q, qa = 255 * q, qr = cr * q, qg = cg * q, qb = cb * q;
                foreach (ref var v in span)
                {
                    var p = v;
                    v = ((qa + (p >> 24) * n) >> 8) << 24 | ((qr + (p >> 16 & 255) * n) >> 8) << 16 | ((qg + (p >> 8 & 255) * n) >> 8) << 8 | (qb + (p & 255) * n) >> 8;
                }
            }
            acc.AsSpan(a, w + 2).Clear();
        }
    }

    /// <summary>선 하나가 각 픽셀을 얼마나 덮는지 쌓는다(글꼴을 그릴 때 흔히 쓰는 누적 넓이 방식).</summary>
    [MethodImpl(MethodImplOptions.AggressiveOptimization)]
    void Edge(float x0, float y0, float x1, float y1, int w, int h, int stride)
    {
        if (y0 == y1) return;
        float dir = 1;
        if (y0 > y1) { (x0, x1) = (x1, x0); (y0, y1) = (y1, y0); dir = -1; }
        if (y1 <= 0 || y0 >= h) return;
        float slope = (x1 - x0) / (y1 - y0), x = x0;
        if (y0 < 0) { x -= y0 * slope; y0 = 0; }
        for (int y = (int)y0, end = Math.Min(h, (int)MathF.Ceiling(y1)); y < end; y++)
        {
            float dy = Math.Min(y + 1, y1) - Math.Max(y, y0), next = x + slope * dy, d = dy * dir;
            float a = Math.Clamp(Math.Min(x, next), 0, w), b = Math.Clamp(Math.Max(x, next), 0, w);
            x = next;
            int row = y * stride, i = (int)a, j = (int)MathF.Ceiling(b);
            if (j <= i + 1) { float m = (a + b) / 2 - i; acc[row + i] += d - d * m; acc[row + i + 1] += d * m; continue; }
            float s = 1 / (b - a), af = a - i, a0 = .5f * s * (1 - af) * (1 - af), bf = b - j + 1, am = .5f * s * bf * bf;
            acc[row + i] += d * a0;
            if (j == i + 2) acc[row + i + 1] += d * (1 - a0 - am);
            else
            {
                float a1 = s * (1.5f - af);
                acc[row + i + 1] += d * (a1 - a0);
                for (int k = i + 2; k < j - 1; k++) acc[row + k] += d * s;
                acc[row + j - 1] += d * (1 - (a1 + (j - i - 3) * s) - am);
            }
            acc[row + j] += d * am;
        }
    }

    /// <summary>둥근 상자 뒤에 깔리는 옅은 그림자. 상자(위로 lift만큼 올라간 자리)에 완전히 가려지는 안쪽은 건너뛴다.</summary>
    [MethodImpl(MethodImplOptions.AggressiveOptimization)]
    public void Shadow(float x, float y, float w, float h, float r, float blur, float alpha, float lift)
    {
        float cx = X + (x + w / 2) * Scale, cy = Y + (y + h / 2) * Scale, hw = (w / 2 - r) * Scale, hh = (h / 2 - r) * Scale, rr = r * Scale, bl = blur * Scale;
        int l = Math.Max(0, (int)(cx - hw - rr - bl)), t = Math.Max(0, (int)(cy - hh - rr - bl));
        int R = Math.Min(W, (int)(cx + hw + rr + bl) + 1), B = Math.Min(H, (int)(cy + hh + rr + bl) + 1);
        int inL = (int)(X + (x + 1) * Scale) + 1, inR = (int)(X + (x + w - 1) * Scale) - 1;
        int inT = (int)(Y + (y - lift + r * 1.6f) * Scale), inB = (int)(Y + (y - lift + h - r * 1.6f) * Scale);
        for (int py = t; py < B; py++)
        {
            float qy = MathF.Abs(py + .5f - cy) - hh;
            for (int px = l; px < R; px++)
            {
                if (px == inL && py > inT && py < inB && inR > inL) px = inR;
                float qx = MathF.Abs(px + .5f - cx) - hw;
                float d = MathF.Sqrt(MathF.Max(qx, 0) * MathF.Max(qx, 0) + MathF.Max(qy, 0) * MathF.Max(qy, 0)) + MathF.Min(MathF.Max(qx, qy), 0) - rr;
                if (d >= bl) continue;
                float k = Math.Clamp(.5f - d / (2 * bl), 0, 1);
                Px[py * W + px] = (uint)(k * k * (3 - 2 * k) * alpha * Alpha * 255) << 24;
            }
        }
    }
}
