namespace Ieum.Core.Ui;

/// <summary>알림 영역 위에 뜨는 안내 창의 그림. 오른쪽 아래를 기준으로 커지고 작아진다. 크기 단위는 배율 100%의 픽셀.</summary>
public sealed class PanelView(Guide guide, float scale, float windowsAspect, bool still)
{
    /// <summary>창 폭, 화면 가장자리와의 간격, 그림자가 놓일 왼쪽·위 여백, 가장 긴 화면의 높이.</summary>
    public const float Width = 348, Gap = 12, Room = 28, MaxHeight = 520;
    const float Pad = 24, Inner = Width - Pad * 2;
    const uint Ink = 0x1D1D1F, Gray = 0x6E6E73, Blue = 0x0071E3, Soft = 0xF5F5F7, Press = 0xE8E8ED, White = 0xFFFFFF, Line = 0xD2D2D7;

    public static (int W, int H) PixelSize(float scale) => ((int)MathF.Ceiling((Width + Gap + Room) * scale), (int)MathF.Ceiling((MaxHeight + Gap + Room) * scale));

    Spring open = new(0, .32f), height = new(0, .36f), toggle = new(guide.Auto ? 1 : 0, .28f), press = new(0, .18f), reply = new(0, .3f);
    Page page;
    Spring[] lit = [];
    /// <summary>상태판에 보여 줄 모니터 배치.</summary>
    public Board? Board { get; set; }
    /// <summary>넘어가는 방법 안내(상대가 놓인 쪽에 맞춤).</summary>
    public byte Edge { get; set; } = 2;
    uint[]? shot;                                // 화면이 바뀌는 순간의 모습
    double since, lead, now = -1, linkedAt, foundAt;
    bool connected, found;
    readonly List<(float X, float Y, float W, float H, Act Act)> hits = [];
    Act hover, down;
    float mx = -1, my = -1;

    /// <summary>화면에 무언가 남아 있음(닫히는 중 포함).</summary>
    public bool Visible => guide.Page != Page.None || open.Value > 0;

    /// <summary>한 장 그린다. 더 움직일 것이 있으면 true.</summary>
    public bool Frame(Canvas c, double t)
    {
        var dt = now < 0 ? 1f / 60 : (float)Math.Clamp(t - now, 0, .034);
        now = t;
        if (guide.Page != page && guide.Page != Page.None)
        {
            shot = open.Value > .5f && !still ? (uint[])c.Px.Clone() : null;
            lead = shot is null ? .04 : .09;
            page = guide.Page; since = t;
            if (connected != guide.Connected) { connected = guide.Connected; linkedAt = t; }
            toggle.Jump(guide.Auto ? 1 : 0); reply.Jump(0);
            if (open.Value <= .01f) height.Jump(0);
            down = hover = Act.None;
        }
        if (connected != guide.Connected) { connected = guide.Connected; linkedAt = t; }
        if (found != guide.Found) { found = guide.Found; foundAt = t; }
        open.Target = guide.Page == Page.None ? 0 : 1;
        toggle.Target = guide.Auto ? 1 : 0;
        press.Target = down != Act.None && down == hover ? 1 : 0;
        reply.Target = guide.Confirmed ? 1 : 0;
        height.Target = Draw(null, page, 0);
        if (height.Value == 0) height.Jump(height.Target);
        if (still) { open.Jump(open.Target); height.Jump(height.Target); toggle.Jump(toggle.Target); press.Jump(press.Target); reply.Jump(reply.Target); }
        else { open.Step(dt); height.Step(dt); toggle.Step(dt); press.Step(dt); reply.Step(dt); }

        // 마우스가 있는 모니터의 파란 표시는 스르륵 옮겨 간다
        var boxes = Board?.Boxes ?? [];
        if (lit.Length != boxes.Length) lit = [.. boxes.Select(b => new Spring(b.On ? 1 : 0, .3f))];
        var moving = false;
        for (int i = 0; i < lit.Length; i++)
        {
            lit[i].Target = boxes[i].On ? 1 : 0;
            if (still || page != Page.Status) lit[i].Jump(lit[i].Target); else lit[i].Step(dt);
            moving |= !lit[i].Settled;
        }

        c.Clear();
        hits.Clear();
        if (open.Value <= .001f && open.Target == 0) { open.Jump(0); page = Page.None; shot = null; return false; }
        var h = height.Value;
        c.Scale = scale; c.X = Room * scale; c.Y = MathF.Round((MaxHeight + Room) * scale) - h * scale;
        c.ScaleAt(Width - 40, h + 6, .92f + .08f * open.Value);
        c.Shadow(0, 8, Width, h, 22, 26, .22f, 8);
        c.Fill(Shape.Round(-.5f, -.5f, Width + 1, h + 1, 22), 0x000000, .10f);
        c.Fill(Shape.Round(0, 0, Width, h, 22), White);
        c.ClipTo(0, 0, Width, h);

        // 페이드 스루: 앞 화면이 먼저 사라지고 새 화면이 차례로 올라온다
        var age = t - since - lead;
        using (c.Save()) { c.Offset(0, h - height.Target); Draw(c, page, still ? 99 : age); }
        if (shot is not null)
        {
            var left = 1 - Ease.At(t, since, since + .12);
            if (left > 0) c.Overlay(shot, left); else shot = null;
        }
        c.Dim(open.Value * 1.4f);

        return !still && (moving || shot is not null || age < Busy() || !open.Settled || !height.Settled || !toggle.Settled || !press.Settled || !reply.Settled
            || t - linkedAt < 1 || t - foundAt < 1 || Spinning);
    }

    bool Spinning => page switch
    {
        Page.Pair => !guide.Found,
        Page.Toast => !guide.Connected,
        Page.Code => guide.Confirmed,
        _ => false,
    };

    /// <summary>화면이 뜬 뒤 움직임이 이어지는 시간. 설명 그림은 세 번 보여 주고 멈춘다.</summary>
    double Busy() => page switch { Page.Pair => MacLoop * 3, Page.Cross => 1 + CrossLoop * 3, Page.Where => WhereLoop * 3, _ => 1.4 };
    const double MacLoop = 4.4, CrossLoop = 3.4, WhereLoop = 5.4;
    /// <summary>반복 그림의 지금 시각. 세 번 돌면 뜻이 가장 잘 보이는 순간(rest)에서 멈춘다.</summary>
    static double Loop(double t, double loop, double rest) => t < 0 ? 0 : t >= loop * 2 + rest ? rest : t % loop;

    // ── 마우스 ─────────────────────────────

    (float X, float Y) Local(int px, int py) => (px / scale - Room, py / scale - (MaxHeight + Room - height.Value) - (height.Value - height.Target));
    Act HitAt(float x, float y)
    {
        // 숫자 확인은 창이 뜨는 순간 실수로 눌리지 않게 잠깐 기다린다
        if (page != guide.Page || (page == Page.Code && now - since < .5)) return Act.None;
        foreach (var r in hits) if (x >= r.X && x < r.X + r.W && y >= r.Y && y < r.Y + r.H) return r.Act;
        return Act.None;
    }
    public void MouseMove(int px, int py) { (mx, my) = Local(px, py); hover = HitAt(mx, my); guide.Hover = true; }
    public void MouseLeave() { hover = Act.None; mx = my = -1; guide.Hover = false; }
    public void MouseDown(int px, int py) { MouseMove(px, py); down = hover; }
    /// <summary>누른 곳에서 뗐을 때만 그 동작을 돌려준다.</summary>
    public Act MouseUp(int px, int py) { MouseMove(px, py); var a = down == hover ? down : Act.None; down = Act.None; return a; }

    string Side => Edge switch { 1 => "왼쪽", 3 => "위쪽", 4 => "아래쪽", _ => "오른쪽" };

    void Hit(float x, float y, float w, float h, Act a) => hits.Add((x, y, w, h, a));

    // ── 화면 ─────────────────────────────

    /// <summary>화면 하나를 그리고 높이를 돌려준다. c가 없으면 높이만 잰다.</summary>
    float Draw(Canvas? c, Page p, double t)
    {
        const float art = 150, artTop = 116;
        switch (p)
        {
            case Page.Pair:
                if (c is null) return artTop + art + 58;
                Head(c, t, guide.Replacing ? "새 맥에서 한 번만 눌러 주세요" : "맥에서 한 번만 눌러 주세요", "맥 화면 맨 위의 이음 아이콘을 누르고", "‘새 기기 연결…’을 고르세요.");
                CloseButton(c, t);
                using (Rise(c, t, 2)) MacArt(c, Pad, artTop, Inner, art, Loop(t - .3, MacLoop, 2.75));
                using (Rise(c, t, 3)) Finding(c, Pad, artTop + art + 29);
                return 0;

            case Page.Code:
                if (c is null) return 260;
                var wait = reply.Value;
                if (wait < .5f) using (c.Fade(1 - wait * 2)) Head(c, t, "맥에도 같은 숫자가 보이나요?", "양쪽 숫자가 같을 때만 이어 주세요.");
                if (wait > .5f) using (c.Fade(wait * 2 - 1)) Head(c, 99, "맥에서도 눌러 주세요", "맥 화면에서 ‘맞음’을 누르면 끝나요.");
                Digits(c, t, 139);
                using (Rise(c, t, 3))
                {
                    const float top = 188, w = (Inner - 8) / 2;
                    if (wait < .5f) using (c.Fade(1 - wait * 2))
                    {
                        Button(c, Pad, top, w, "달라요", Act.No, false, !guide.Confirmed);
                        Button(c, Pad + w + 8, top, w, "같아요", Act.Yes, true, !guide.Confirmed);
                    }
                    if (wait > .5f) using (c.Fade(wait * 2 - 1)) { Spinner(c, Width / 2, top + 24, 11); }
                }
                return 0;

            case Page.Cross:
                if (c is null) return 72 + 100 + art + 20 + 48 + Pad;
                Check(c, Pad + 22, Pad + 22, 22, t - .05);
                using (c.Save()) { c.Offset(0, 58); Head(c, t - .1, "맥과 연결됐어요", Edge == 0 ? "맥에서 Control+Option+W를 누르면" : $"맥 화면 {Side} 끝으로 마우스를 밀면", "이 화면으로 넘어와요."); }
                using (Rise(c, t - .1, 2)) CrossArt(c, Pad, 172, Inner, art, Loop(t - .8, CrossLoop, 2));
                using (Rise(c, t - .1, 3)) Button(c, Pad, 172 + art + 20, Inner, "다음", Act.Next, true);
                return 0;

            case Page.Where:
                if (c is null) return artTop + art + 12 + 52 + 12 + 48 + Pad;
                Head(c, t, "이음은 시계 옆에 있어요", "안 보이면 화살표를 눌러 보세요.", "밖으로 끌어 두면 늘 보여요.");
                using (Rise(c, t, 2)) WhereArt(c, Pad, artTop, Inner, art, Loop(t - .4, WhereLoop, 4.3));
                using (Rise(c, t, 3)) AutoRow(c, Pad, artTop + art + 12, 0);
                using (Rise(c, t, 4)) Button(c, Pad, artTop + art + 76, Inner, "확인", Act.Done, true);
                return 0;

            case Page.Toast:
                if (c is null) return 76;
                using (Rise(c, t, 0))
                {
                    c.Fill(Shape.Round(18, 18, 40, 40, 11), Ink);
                    c.Icon("swap", 38, 38, 21, White);
                    var on = guide.Connected ? Ease.Out(now, linkedAt, linkedAt + .25) : 0;
                    if (still) on = guide.Connected ? 1 : 0;
                    using (c.Save()) { c.Alpha *= Math.Max(0, 1 - on * 2); c.TextMiddle("맥을 찾고 있어요", 70, 28.5f, 15.5f, Weight.SemiBold, Ink); Spinner(c, Width - 34, 38, 9); }
                    using (c.Save()) { c.Alpha *= Math.Max(0, on * 2 - 1); c.Offset(0, 6 * (1 - on)); c.TextMiddle("맥과 연결됐어요", 70, 28.5f, 15.5f, Weight.SemiBold, Ink); }
                    if (on > 0) Check(c, Width - 34, 38, 11, still ? 99 : now - linkedAt);
                    c.TextMiddle("이음은 시계 옆에 있어요", 70, 49, 13.5f, Weight.Medium, Gray);
                }
                return 0;

            case Page.NotFound:
                if (c is null) return 116 + 112 + 20 + 48 + Pad;
                Head(c, t, guide.Replacing ? "새 맥을 찾지 못했어요" : "맥을 찾지 못했어요", "두 가지를 확인해 주세요.", "찾으면 저절로 이어져요.");
                CloseButton(c, t);
                using (Rise(c, t, 2)) c.Fill(Shape.Round(Pad, 116, Inner, 112, 16), Soft);
                using (Rise(c, t, 2)) { c.Icon("laptop", Pad + 28, 144, 24, Ink); c.TextMiddle("맥에 이음이 켜져 있나요?", Pad + 54, 144, 15, Weight.Medium, Ink); }
                using (Rise(c, t, 3)) { c.Icon("wifi", Pad + 28, 200, 22, Ink); c.TextMiddle("맥과 같은 공유기를 쓰고 있나요?", Pad + 54, 200, 15, Weight.Medium, Ink); }
                using (Rise(c, t, 4))
                {
                    const float w = (Inner - 8) / 2;
                    Button(c, Pad, 248, w, "기록 보기", Act.Logs, false);
                    Button(c, Pad + w + 8, 248, w, "다시 찾기", Act.Retry, true);
                }
                return 0;

            case Page.Status:
                var map = Board is null ? 0 : BoardHeight + 8;
                if (c is null) return 88 + map + 52 * 4 + 10;
                using (Rise(c, t, 0))
                {
                    c.Fill(Shape.Oval(Pad + 5, 35, 5), guide.Connected ? Blue : Line);
                    c.TextMiddle(guide.Connected ? "맥과 연결됐어요" : guide.NeedsPairing ? "아직 연결한 맥이 없어요" : "맥을 찾고 있어요", Pad + 19, 35, 18, Weight.Bold, Ink);
                    c.TextMiddle(guide.Connected ? Edge == 0 ? "맥에서 Control+Option+W로 넘어와요" : $"맥 {Side} 끝으로 밀거나 Control+Option+W" : guide.NeedsPairing ? "아래 ‘맥 연결하기’를 눌러 시작하세요" : "맥에서 이음을 켜면 저절로 이어져요", Pad, 62, 13.5f, Weight.Medium, Gray);
                }
                if (map > 0) using (Rise(c, t, 1)) BoardArt(c, Pad, 86, Inner);
                using (Rise(c, t, 2)) AutoRow(c, Pad, 88 + map, 10);
                using (Rise(c, t, 3)) Row(c, 140 + map, guide.NeedsPairing ? "맥 연결하기" : "맥 바꾸기", Act.Replace, true);
                using (Rise(c, t, 4)) Row(c, 192 + map, "기록 보기", Act.Logs, true);
                using (Rise(c, t, 5)) Row(c, 244 + map, "이음 끄기", Act.Quit, false);
                return 0;
        }
        return 76;
    }

    // ── 모니터 배치 ─────────────────────────────

    const float BoardPad = 14, BoardMax = 170;
    float BoardScale => (float)Math.Min((Inner - BoardPad * 2) / Board!.W, BoardMax / Board.H);
    float BoardHeight => (float)Board!.H * BoardScale + BoardPad * 2;

    void BoardArt(Canvas c, float x, float y, float w)
    {
        float k = BoardScale, h = BoardHeight, ox = x + (w - (float)Board!.W * k) / 2, oy = y + BoardPad;
        c.Fill(Shape.Round(x, y, w, h, 14), Soft);
        for (int i = 0; i < Board.Boxes.Length; i++)
        {
            var b = Board.Boxes[i];
            float bx = ox + (float)b.X * k, by = oy + (float)b.Y * k, bw = Math.Max(4, (float)b.W * k - 2), bh = Math.Max(4, (float)b.H * k - 2), r = Math.Min(6, bh / 3), on = i < lit.Length ? Math.Clamp(lit[i].Value, 0, 1) : 0;
            if (b.Linked)
            {
                c.Fill(Shape.Round(bx, by, bw, bh, r), 0xC7C7CC);
                c.Fill(Shape.Round(bx, by, bw, bh, r), Blue, on);
                var line = 1.5f + .5f * on;
                c.Fill(Shape.Round(bx + line, by + line, bw - line * 2, bh - line * 2, Math.Max(1, r - line)), White);
                c.Fill(Shape.Round(bx + line, by + line, bw - line * 2, bh - line * 2, Math.Max(1, r - line)), 0xEAF3FD, on);
            }
            else Dashes(c, bx, by, bw, bh, r);
            if (bh < 18 || bw < 24) continue;
            var name = Label(b.Name);
            float ns = 12;
            while (ns > 10 && Art.Width(name, ns, Weight.SemiBold) > bw - 6) ns -= .5f;
            name = Fit(name, ns, bw - 6);
            var size = b.Size;
            float s = 11;
            while (s > 8.5f && Art.Width(size, s, Weight.Medium) > bw - 6) s -= .5f;
            var two = size.Length > 0 && bh >= 36 && Art.Width(size, s, Weight.Medium) <= bw - 6;
            float cx = bx + bw / 2, cy = by + bh / 2 + (b.Linked ? .5f : 0);      // 실제 글자 모양으로 재서 맞춤("연결 안 됨"은 받침이 있어 그대로)
            c.TextCenter(name, cx, two ? cy - 8.5f : cy, ns, Weight.SemiBold, b.Linked ? Ink : 0x8A8A8Fu);
            if (two) c.TextCenter(size, cx, cy + 8.5f, s, Weight.Medium, Gray);
        }
    }

    /// <summary>그릴 수 있는 이름. 그림 문자는 빼고, 모르는 글자가 있으면 "모니터"로 쓴다.</summary>
    public static string Label(string name)
    {
        var s = string.Concat(name.Where(ch => char.IsLetterOrDigit(ch) || Art.Has(ch.ToString(), Weight.SemiBold))).Trim();
        return s.Length > 0 && Art.Has(s, Weight.SemiBold) ? s : "모니터";
    }

    /// <summary>자리에 넘치는 이름은 끝을 줄인다.</summary>
    static string Fit(string s, float size, float w)
    {
        if (Art.Width(s, size, Weight.SemiBold) <= w) return s;
        while (s.Length > 1 && Art.Width(s + "…", size, Weight.SemiBold) > w) s = s[..^1];
        return s.TrimEnd() + "…";
    }

    /// <summary>끊긴 쪽 모니터의 점선 테두리.</summary>
    static void Dashes(Canvas c, float x, float y, float w, float h, float r)
    {
        var p = new List<(float X, float Y)>();
        void Corner(float cx, float cy, float from) { for (int i = 0; i <= 4; i++) { var a = from + MathF.PI / 2 * i / 4; p.Add((cx + r * MathF.Cos(a), cy + r * MathF.Sin(a))); } }
        const float q = .75f;                                // 선 두께의 절반만큼 안쪽
        x += q; y += q; w -= q * 2; h -= q * 2;
        Corner(x + w - r, y + r, -MathF.PI / 2); Corner(x + w - r, y + h - r, 0); Corner(x + r, y + h - r, MathF.PI / 2); Corner(x + r, y + r, MathF.PI);
        p.Add(p[0]);
        float total = 0;
        for (int i = 1; i < p.Count; i++) total += Far(p[i - 1], p[i]);
        int n = Math.Max(4, (int)(total / 7));
        for (int d = 0; d < n; d++)
        {
            float a = total * d / n, b = a + total / n * .55f, at = 0;
            var dash = new List<(float, float)>();
            for (int i = 1; i < p.Count; i++)
            {
                float len = Far(p[i - 1], p[i]), from = Math.Max(a, at), to = Math.Min(b, at + len);
                if (to > from && len > 0)
                {
                    (float, float) On(float v) => (Ease.Mix(p[i - 1].X, p[i].X, (v - at) / len), Ease.Mix(p[i - 1].Y, p[i].Y, (v - at) / len));
                    if (dash.Count == 0) dash.Add(On(from));
                    dash.Add(On(to));
                }
                at += len;
            }
            if (dash.Count > 1) c.Stroke(System.Runtime.InteropServices.CollectionsMarshal.AsSpan(dash), 1.4f, 0xB0B0B6);
        }
        static float Far((float X, float Y) a, (float X, float Y) b) => MathF.Sqrt((a.X - b.X) * (a.X - b.X) + (a.Y - b.Y) * (a.Y - b.Y));
    }

    // ── 부품 ─────────────────────────────

    /// <summary>순차 등장: 차례(i)가 늦을수록 조금 뒤에 아래에서 떠오른다.</summary>
    static Canvas.Group Rise(Canvas c, double t, int i)
    {
        var k = Ease.Out(t, i * .045, i * .045 + .34);
        var s = c.Fade(k);
        c.Offset(0, 12 * (1 - k));
        return s;
    }

    static void Head(Canvas c, double t, string title, params string[] sub)
    {
        using (Rise(c, t, 0)) c.TextMiddle(title, Pad, 35, 21, Weight.Bold, Ink);
        using (Rise(c, t, 1)) for (int i = 0; i < sub.Length; i++) c.TextMiddle(sub[i], Pad, 66 + i * 22, 15, Weight.Medium, Gray);
    }

    void CloseButton(Canvas c, double t)
    {
        const float x = Width - 28, y = 28;
        Hit(x - 20, y - 20, 40, 40, Act.Close);
        if (hover == Act.Close) c.Fill(Shape.Oval(x, y, 14), Press, .9f);
        c.Icon("xmark", x, y, 13, Gray, Ease.At(t, .1, .3));
    }

    void Button(Canvas c, float x, float y, float w, string label, Act act, bool main, bool live = true)
    {
        const float h = 48;
        if (live) Hit(x, y, w, h, act);
        using var _ = c.Save();
        if (live && down == act) c.ScaleAt(x + w / 2, y + h / 2, 1 - .035f * press.Value);
        var lit = live && hover == act;
        c.Fill(Shape.Round(x, y, w, h, 14), main ? lit ? 0x3A3A3Cu : Ink : lit ? Press : Soft);
        c.TextCenter(label, x + w / 2, y + h / 2, 16, Weight.SemiBold, main ? White : Ink);
    }

    void Row(Canvas c, float y, string label, Act act, bool arrow)
    {
        Hit(Pad - 12, y, Inner + 24, 52, act);
        if (hover == act) c.Fill(Shape.Round(Pad - 12, y + 3, Inner + 24, 46, 12), down == act ? Press : Soft);
        c.TextMiddle(label, Pad, y + 26, 15.5f, Weight.Medium, Ink);
        if (arrow) c.Icon("right", Width - Pad - 6, y + 26, 13, 0xA1A1A6);
    }

    /// <summary>스위치 줄. bleed는 마우스를 올렸을 때 색이 좌우로 넘치는 폭.</summary>
    void AutoRow(Canvas c, float x, float y, float bleed)
    {
        if (guide.CanAuto) Hit(x - bleed, y, Inner + bleed * 2, 52, Act.Auto);
        if (guide.CanAuto) c.TextMiddle("윈도우를 켜면 이음도 켜기", x, y + 26, 15.5f, Weight.Medium, Ink);
        else
        {
            c.TextMiddle("윈도우를 켜면 이음도 켜기", x, y + 17, 15.5f, Weight.Medium, 0xA1A1A6);
            c.TextMiddle("압축을 푼 뒤 켤 수 있어요", x, y + 37, 13, Weight.Medium, Gray);
        }
        float k = toggle.Value, tx = x + Inner - 46, ty = y + 12;
        using var _ = c.Save();
        if (!guide.CanAuto) c.Alpha *= .45f;
        c.Fill(Shape.Round(tx, ty, 46, 28, 14), Line);
        c.Fill(Shape.Round(tx, ty, 46, 28, 14), Blue, Math.Clamp(k, 0, 1));
        var wide = down == Act.Auto ? 3 * press.Value : 0;       // 누르는 동안 손잡이가 살짝 늘어난다
        c.Fill(Shape.Round(tx + 2.5f + (18 - wide) * k, ty + 2.5f, 23 + wide, 23, 11.5f), White);
    }

    /// <summary>맥을 찾는 중 → 찾음.</summary>
    void Finding(Canvas c, float x, float cy)
    {
        var k = !guide.Found ? 0 : still ? 1 : Ease.Out(now, foundAt, foundAt + .25);
        using (c.Save()) { c.Alpha *= Math.Max(0, 1 - k * 2); Spinner(c, x + 9, cy, 8); c.TextMiddle("맥을 찾고 있어요", x + 28, cy, 14, Weight.Medium, Gray); }
        if (k <= 0) return;
        using (c.Save()) { c.Alpha *= Math.Max(0, k * 2 - 1); c.TextMiddle("맥을 찾았어요. 맥에서 누르면 이어져요.", x + 28, cy, 14, Weight.Medium, Ink); }
        Check(c, x + 9, cy, 9, still ? 99 : now - foundAt);
    }

    void Spinner(Canvas c, float x, float y, float r)
    {
        c.Arc(x, y, r, 0, MathF.Tau, r * .28f, Press);
        c.Arc(x, y, r, (float)(now / .85 % 1) * MathF.Tau, 1.6f, r * .28f, Blue);
    }

    /// <summary>체크 그리기: 동그라미가 먼저 튀어나오고 체크가 그어진다.</summary>
    static void Check(Canvas c, float x, float y, float r, double t)
    {
        if (t <= 0) return;
        var s = new Spring(0, .34f, .72f) { Target = 1 };
        s.Step((float)Math.Min(t, 3));
        c.Fill(Shape.Oval(x, y, r * Math.Max(0, s.Value)), Blue);
        float k = Ease.InOut(t, .14, .42);
        if (k <= 0) return;
        (float X, float Y) a = (x - r * .40f, y + r * .03f), b = (x - r * .11f, y + r * .32f), d = (x + r * .42f, y - r * .29f);
        const float turn = .36f;
        if (k <= turn) c.Stroke([a, (Ease.Mix(a.X, b.X, k / turn), Ease.Mix(a.Y, b.Y, k / turn))], r * .19f, White);
        else { var q = (k - turn) / (1 - turn); c.Stroke([a, b, (Ease.Mix(b.X, d.X, q), Ease.Mix(b.Y, d.Y, q))], r * .19f, White); }
    }

    /// <summary>숫자 굴러가기: 자리마다 조금씩 늦게 아래에서 굴러 올라온다.</summary>
    void Digits(Canvas c, double t, float cy)
    {
        const float step = 34, gap = 18, size = 46;
        var x = Width / 2 - (step * 6 + gap) / 2 + step / 2;
        for (int i = 0; i < guide.Code.Length; i++, x += step)
        {
            if (i == 3) x += gap;
            var s = new Spring(1, .42f, .82f) { Target = 0 };
            var at = t - .12 - i * .05;
            if (at > 0) s.Step((float)Math.Min(at, 3));
            using var _ = c.Save();
            c.ClipTo(x - step / 2, cy - 26, step, 52);
            c.Alpha *= Ease.At(at, 0, .16);
            c.TextCenter(guide.Code[i].ToString(), x, cy + 40 * s.Value, size, Weight.Bold, Ink);
        }
    }

    // ── 설명 그림 ─────────────────────────────

    static void Pointer(Canvas c, float x, float y, float pressed, float alpha = 1)
    {
        var s = 21 * (1 - .14f * pressed);
        c.Icon("pointer", x, y, s * 1.22f, White, alpha);
        c.Icon("pointer", x + .9f, y + 1.7f, s, Ink, alpha);
    }
    static float Tap(double t, double at) => Ease.At(t, at - .1, at) - Ease.At(t, at + .04, at + .18);

    /// <summary>맥 메뉴 막대에서 이음 아이콘을 누르고 "새 기기 연결…"을 고르는 모습.</summary>
    static void MacArt(Canvas c, float x, float y, float w, float h, double t)
    {
        c.Fill(Shape.Round(x, y, w, h, 16), 0xE4E8EF);
        c.Fill(Shape.Round(x, y, w, 26, 16, 0), 0xFBFBFD);
        using var clip = c.Save();
        c.ClipTo(x, y, w, h);
        float iconX = x + w - 112, bar = y + 13, out_ = 1 - Ease.At(t, 3.9, 4.15);
        var on = Ease.At(t, 1.1, 1.18) * out_;
        c.Fill(Shape.Round(iconX - 14, y + 3, 28, 20, 5), Ink, .12f * on);
        c.Icon("swap", iconX, bar, 14, Ink);
        c.Icon("wifi", x + w - 80, bar, 15, Ink);
        c.TextMiddle("오후 2:30", x + w - 63, bar, 11.5f, Weight.Medium, Ink);

        var menu = Ease.Out(t, 1.14, 1.4);
        float mw = 172, mx = x + w - 18 - mw, my = y + 31, itemY = my + 5 + 24 * 2;
        if (menu > 0 && out_ > 0) using (c.Save())
        {
            c.Alpha *= menu * out_;
            c.ScaleAt(iconX, my, .94f + .06f * menu);
            c.Fill(Shape.Round(mx - .5f, my - .5f, mw + 1, 107, 10), 0x000000, .10f);
            c.Fill(Shape.Round(mx, my, mw, 106, 9.5f), White);
            var pick = Ease.At(t, 2.2, 2.28);
            var blink = t is > 2.95 and < 3.03 ? 0 : 1;                  // 맥 메뉴처럼 고른 줄이 한 번 깜빡인다
            c.Fill(Shape.Round(mx + 5, itemY, mw - 10, 24, 6), Blue, pick * blink);
            string[] items = ["윈도우로 넘기기", "화면 끝으로 넘기기", "새 기기 연결…", "기록 폴더 열기"];
            for (int i = 0; i < items.Length; i++)
            {
                c.TextMiddle(items[i], mx + 14, my + 17 + 24 * i, 12.5f, i == 2 ? Weight.SemiBold : Weight.Medium, i == 2 ? Ink : 0x8E8E93);
                if (i == 2 && pick * blink > 0) c.TextMiddle(items[i], mx + 14, my + 17 + 24 * i, 12.5f, Weight.SemiBold, White, pick * blink);
            }
        }
        float go = Ease.InOut(t, .2, 1), down = Ease.InOut(t, 1.6, 2.3), back = Ease.InOut(t, 3.9, 4.4);
        float px = Ease.Mix(Ease.Mix(x + 70, iconX + 1, go), mx + 104, down), py = Ease.Mix(Ease.Mix(y + 112, bar + 2, go), itemY + 13, down);
        Pointer(c, Ease.Mix(px, x + 70, back), Ease.Mix(py, y + 112, back), Tap(t, 1.1) + Tap(t, 2.95));
    }

    /// <summary>맥 끝에서 윈도우로 마우스가 넘어가는 모습. 윈도우는 놓은 쪽에, 실제 모니터 비율로 그린다.</summary>
    void CrossArt(Canvas c, float x, float y, float w, float h, double t)
    {
        c.Fill(Shape.Round(x, y, w, h, 16), Soft);
        var tall = Edge is 3 or 4;                        // 위아래로 놓였으면 두 화면을 작게 쌓는다
        float wh = tall ? 60 : windowsAspect < 1 ? 110 : 84, ww = Math.Clamp(wh * windowsAspect, 50, 134), mw = tall ? 96 : 134, mh = tall ? 60 : 86, gap = tall ? 10 : 12;
        float cx = x + w / 2, cy = y + h / 2, k = Ease.InOut(t, .3, 1.7), over, px, py;
        float mx = cx, my = cy, wx = cx, wy = cy;         // 두 화면의 가운데
        if (tall)
        {
            float d = Edge == 3 ? -1 : 1;
            my = cy - d * (gap + wh) / 2; wy = cy + d * (gap + mh) / 2;
            px = cx + Math.Min(14, ww / 2 - 19); py = Ease.Mix(my + 4, wy + 4, k);
            over = Ease.At(d * py, d * (wy - d * wh / 2) - gap, d * (wy - d * wh / 2));
        }
        else
        {
            float d = Edge == 1 ? -1 : 1;
            mx = cx - d * (gap + ww) / 2; wx = cx + d * (gap + mw) / 2;
            px = Ease.Mix(mx - d * mw * .16f, wx - ww * .08f, k); py = cy + 22 + 6 * MathF.Sin(k * MathF.PI);
            over = Ease.At(d * px, d * (wx - d * ww / 2) - gap, d * (wx - d * ww / 2));
        }
        if (Edge == 0) over = Ease.At(t, 1, 1.2);         // 단축키로만 넘어올 때는 마우스 없이 표시만 옮긴다
        over *= 1 - Ease.At(t, 3.05, 3.3);
        Screen(mx, my, mw, mh, "맥", 1 - over);
        Screen(wx, wy, ww, wh, "윈도우", over);
        if (Edge != 0) Pointer(c, px, py, 0, Ease.At(t, 0, .2) * (1 - Ease.At(t, 3.05, 3.25)));

        void Screen(float mid, float at, float sw, float sh, string name, float lit)
        {
            float l = mid - sw / 2, top = at - sh / 2;
            c.Fill(Shape.Round(l, top, sw, sh, 9), Line);
            c.Fill(Shape.Round(l, top, sw, sh, 9), Blue, lit);
            c.Fill(Shape.Round(l + 2, top + 2, sw - 4, sh - 4, 7), White);
            c.TextCenter(name, mid, at - 12, 13, Weight.SemiBold, Ink);
        }
    }

    /// <summary>시계 옆 화살표를 열고 이음 아이콘을 밖으로 끌어 두는 모습.</summary>
    static void WhereArt(Canvas c, float x, float y, float w, float h, double t)
    {
        const float bar = 42;
        c.Fill(Shape.Round(x, y, w, h, 16), 0xE4E8EF);
        c.Fill(Shape.Round(x, y + h - bar, w, bar, 0, 16), 0xFBFBFD);
        using var clip = c.Save();
        c.ClipTo(x, y, w, h);
        float by = y + h - bar / 2, slot = x + w - 134, reset = Ease.At(t, 5, 5.3);
        float room = Ease.Out(t, 2.9, 3.2) * (1 - reset);                 // 아이콘이 들어올 자리가 벌어진다
        float arrow = Ease.Mix(slot, slot - 28, room);
        c.TextMiddle("오후 2:30", x + w - 64, by, 12, Weight.Medium, Ink);
        c.Icon("speaker", x + w - 83, by, 14, Ink);
        c.Icon("wifi", x + w - 107, by, 15, Ink);
        var hot = Ease.At(t, 1, 1.08) * (1 - Ease.At(t, 3.7, 3.9));
        c.Fill(Shape.Round(arrow - 12, by - 13, 24, 26, 6), Ink, .09f * hot);
        c.Icon("up", arrow, by, 12, Ink);

        // 화살표 위로 열리는 작은 창
        float open = Ease.Out(t, 1.04, 1.3) * (1 - Ease.At(t, 3.7, 3.9)), fw = 112, fh = 46, fx = slot - fw / 2, fy = y + h - bar - 8 - fh;
        float held = Ease.InOut(t, 2.3, 3.2), tile = fx + fw / 2;
        if (open > 0) using (c.Save())
        {
            c.Alpha *= open;
            c.ScaleAt(slot, fy + fh, .92f + .08f * open);
            c.Fill(Shape.Round(fx - .5f, fy - .5f, fw + 1, fh + 1, 12), 0x000000, .10f);
            c.Fill(Shape.Round(fx, fy, fw, fh, 11.5f), White);
            c.Fill(Shape.Round(tile - 43, fy + 14, 18, 18, 5), Press);
            c.Fill(Shape.Round(tile + 25, fy + 14, 18, 18, 5), Press);
        }
        float ix = Ease.Mix(tile, slot, held), iy = Ease.Mix(fy + fh / 2, by, held);
        var seen = held >= 1 ? 1 - reset : open;
        var ring = Ease.Out(t, 3.3, 3.9);
        if (t > 3.3 && ring < 1) c.Arc(slot, by, 9 + 10 * ring, 0, MathF.Tau, 2, Blue, 1 - ring);
        var landed = Ease.At(t, 3.2, 3.35);
        c.Fill(Shape.Round(ix - 13, iy - 13, 26, 26, 7), Blue, .12f * seen * (held > 0 ? 1 : Ease.At(t, 1.9, 2)));
        c.Icon("swap", ix, iy, 15, Ink, seen);
        if (landed > 0) c.Icon("swap", ix, iy, 15, Blue, landed * (1 - reset));

        float go = Ease.InOut(t, .2, .9), up = Ease.InOut(t, 1.5, 2.05), away = Ease.InOut(t, 3.5, 4.1), back = Ease.InOut(t, 4.9, 5.4);
        float px = Ease.Mix(Ease.Mix(x + 66, slot, go), tile, up), py = Ease.Mix(Ease.Mix(y + 48, by + 2, go), fy + fh / 2 + 3, up);
        if (held > 0) (px, py) = (ix + 1, iy + 3);
        px = Ease.Mix(px, x + 66, Math.Max(away, back)); py = Ease.Mix(py, y + 48, Math.Max(away, back));
        Pointer(c, px, py, Tap(t, 1) + Ease.At(t, 2.12, 2.22) - Ease.At(t, 3.22, 3.34));
    }
}
