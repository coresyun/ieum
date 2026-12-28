using System.Diagnostics;
using Ieum.Core;
using Ieum.Core.Ui;

namespace Ieum.Probe;

static partial class SelfTest
{
    static readonly Connected On = new("mac");

    static void UiTests()
    {
        GuideTests();
        CardTests();
        MotionTests();
        DrawTests();
    }

    static void CardTests()
    {
        CopyState Busy(ulong done) => new(CopyPhase.Busy, 3, 1000, done, CopyFailure.None);
        var canceled = 0;
        CardView Make() => new(1, true) { Cancel = () => canceled++ };
        int Close = (int)(CardView.Room + 323), Top = (int)(CardView.Room + 26);

        var v = Make(); v.Set(Busy(0), 10);
        Check(!v.Visible && v.Due == 11, "card: waits a second");
        v.Tick(10.9); v.Set(new(CopyPhase.Done, 3, 1000, 1000, CopyFailure.None), 10.95); v.Tick(12);
        Check(!v.Visible && v.Due is null, "card: quick copy shows nothing");

        v = Make(); v.Set(Busy(0), 0); v.Tick(1); Check(v.Visible && v.Due is null, "card: appears after a second");
        v.Set(Busy(500), 1.5); v.Set(new(CopyPhase.Done, 3, 1000, 1000, CopyFailure.None), 2);
        Check(v.Visible && v.Due == 5, "card: done stays three seconds");
        v.Click(Close, Top); Check(v.Visible && canceled == 0, "card: done has no close button");
        v.Frame(new Canvas(10, 10), 5); Check(!v.Visible, "card: closes by itself");

        v = Make(); v.Set(Busy(0), 0); v.Tick(1); v.Click(Close + 60, Top); Check(v.Visible, "card: click elsewhere does nothing");
        v.Click(Close, Top); v.Frame(new Canvas(10, 10), 1.1); Check(!v.Visible && canceled == 1, "card: close cancels the copy");
        v.Set(new(CopyPhase.Cancelled, 3, 1000, 100, CopyFailure.None), 1.2); Check(!v.Visible && v.Due is null, "card: cancelled says nothing");

        v = Make(); v.Set(Busy(0), 0); v.Set(new(CopyPhase.Failed, 3, 1000, 0, CopyFailure.Lost), .2);
        Check(v.Visible && v.Due == 8.2, "card: failure always shows");
        v.Click(Close, Top); v.Frame(new Canvas(10, 10), .3); Check(!v.Visible && canceled == 1, "card: closing a failure cancels nothing");
        v.Set(Busy(0), 20); Check(!v.Visible && v.Due == 21, "card: next copy starts over");

        Check(CardView.Sizes(248 << 20, 96 << 20) == "248MB 중 96MB", "card: megabytes");
        Check(CardView.Sizes(5_368_709_120, 1_288_490_189) == "5.0GB 중 1.2GB", "card: gigabytes " + CardView.Sizes(5_368_709_120, 1_288_490_189));
        Check(CardView.Sizes(900, 1) == "1KB 중 1KB" && CardView.Sizes(1000, 2000) == "1KB 중 1KB", "card: small and overshoot");

        // 실제로 그려지고, 글자가 카드 밖으로 나가지 않는다
        foreach (var why in Enum.GetValues<CopyFailure>())
        {
            var (w, h) = CardView.PixelSize(2);
            var c = new Canvas(w, h); var d = new CardView(2, true);
            d.Set(new(CopyPhase.Failed, 99999, ulong.MaxValue, 5, why), 0); d.Frame(c, .1);
            int right = 0;
            for (int y = (int)((CardView.Room + 40) * 2); y < (CardView.Room + 70) * 2; y++) for (int x = 0; x < w; x++) if ((c.Px[y * w + x] & 0xFFFFFF) < 0x909090 && c.Px[y * w + x] >> 24 == 255) right = Math.Max(right, x);
            Check(right > 200 && right < (CardView.Room + CardView.Width - 18) * 2, $"card: reason fits ({why}) {right / 2f - CardView.Room}");
        }
    }

    static void GuideTests()
    {
        var asks = new List<Ask>();
        Guide Make(bool pairing, bool seen = true, bool quiet = false, bool auto = false, bool can = true) { asks.Clear(); return new(pairing, seen, quiet, auto, can, asks.Add); }

        // 처음 실행부터 끝까지
        var g = Make(true, false);
        g.Start(0); Check(g.Page == Page.Pair && g.Due == 60, "guide: first run asks to press on mac");
        g.Link(new Waiting(), 1); Check(g.Found && g.Due is null, "guide: mac found, no timeout");
        g.Tick(60); Check(g.Page == Page.Pair, "guide: stays while waiting for mac");
        g.ShowCode("194241", 61); Check(g.Page == Page.Code && !g.Confirmed, "guide: code");
        g.IconClicked(61); g.Away(61); Check(g.Page == Page.Code, "guide: code is not dismissed by accident");
        g.Click(Act.Yes, 62); Check(g.Confirmed && asks.SequenceEqual([Ask.Yes]), "guide: yes");
        g.Link(On, 63); g.CodeEnded(63); Check(g.Page == Page.Cross, "guide: connected page");
        g.Tick(500); Check(g.Page == Page.Cross, "guide: connected page stays until pressed");
        g.Click(Act.Next, 501); Check(g.Page == Page.Where && g.Auto, "guide: where page, autostart preselected");
        Check(!asks.Contains(Ask.AutoOn), "guide: autostart not applied before confirm");
        g.Click(Act.Auto, 501.5); g.Click(Act.Auto, 501.6);
        g.Click(Act.Done, 502); Check(g.Page == Page.None && asks.TakeLast(2).SequenceEqual([Ask.AutoOn, Ask.Seen]), "guide: done applies autostart");
        g.Click(Act.Done, 503);

        // 자동 실행을 끄고 확인
        g = Make(true, false); g.Start(0); g.Link(On, 1); g.Click(Act.Next, 2); g.Click(Act.Auto, 3); g.Click(Act.Done, 4);
        Check(asks.Contains(Ask.AutoOff) && !asks.Contains(Ask.AutoOn), "guide: autostart declined");

        // 처음 연결: 맥은 '새 기기 연결'을 누르기 전에는 대답하지 않으므로 넉넉히 기다린다
        g = Make(true, false); g.Start(0); g.Tick(30); Check(g.Page == Page.Pair, "guide: first pairing is not hurried");
        g.Tick(60); Check(g.Page == Page.NotFound, "guide: first pairing gives up after a minute");

        // 짝이 없어도 오른쪽 단추로 상태판(이음 끄기)을 열 수 있다
        g = Make(true, false); g.Start(0); g.MenuClicked(1); Check(g.Page == Page.Status && g.NeedsPairing, "guide: menu without a pair");
        g.Click(Act.Replace, 2); Check(g.Page == Page.Pair && !g.Replacing && asks.Count == 0, "guide: first pairing from menu needs no replacement");
        g.ShowCode("111111", 3); g.MenuClicked(4); Check(g.Page == Page.Code, "guide: menu does not hide the code");

        // 안내 도중 잠깐 끊겼다 이어져도 하던 화면과 고른 것을 그대로 둔다
        g = Make(true, false); g.Start(0); g.Link(On, 1); g.Click(Act.Next, 2); g.Click(Act.Auto, 3);
        g.Link(new Disconnected("x"), 4); g.Link(On, 5); Check(g.Page == Page.Where && !g.Auto, "guide: reconnect keeps the page");

        // 압축을 풀지 않고 실행한 동안에는 자동 실행을 켜지도 지우지도 않는다
        g = Make(false, true, false, true, false); g.Start(0); g.Link(On, 1); g.IconClicked(2); g.Click(Act.Replace, 3); g.ReplaceLink(On, 4); g.Click(Act.Next, 5); g.Click(Act.Done, 6);
        Check(!asks.Contains(Ask.AutoOn) && !asks.Contains(Ask.AutoOff), "guide: temp folder leaves autostart alone");

        // 숫자가 다르다고 함 → 처음 화면으로
        g = Make(true, false); g.Start(0); g.ShowCode("111111", 1); g.Click(Act.No, 2); g.CodeEnded(2);
        Check(g.Page == Page.Pair && g.Due == 62 && asks.SequenceEqual([Ask.No]), "guide: refused code");

        // 못 찾음 → 나중에 찾음
        g = Make(true, false); g.Start(0); g.Tick(60); Check(g.Page == Page.NotFound, "guide: not found after a minute");
        g.Link(new Waiting(), 70); Check(g.Page == Page.Pair, "guide: found later returns by itself");
        g.Link(new Searching(), 71); g.Tick(131); Check(g.Page == Page.NotFound, "guide: lost again");
        g.Click(Act.Retry, 132); Check(g.Page == Page.Pair && asks.Contains(Ask.Retry), "guide: retry");

        // 다음부터 실행
        Check(PanelView.Label("Studio💻") == "Studio" && PanelView.Label("DELL U2720Q") == "DELL U2720Q", "names: emoji dropped");
        Check(PanelView.Label("💻") == "모니터" && PanelView.Label("書斎") == "모니터", "names: unknown letters fall back");
        g = Make(false); g.Start(0); Check(g.Page == Page.Toast, "guide: later run shows small notice");
        g.Link(On, .5); Check(g.Page == Page.Toast && g.Due == 4.5, "guide: closes 4s after connect");
        g.Hover = true; g.Tick(4.5); Check(g.Page == Page.Toast, "guide: stays under the mouse");
        g.Hover = false; g.Tick(5.5); Check(g.Page == Page.None && g.Due is null, "guide: closes by itself");
        g.Link(new Disconnected("x"), 6); g.Link(On, 7); Check(g.Page == Page.None, "guide: reconnect is silent");
        g = Make(false); g.Start(0); g.Tick(10); Check(g.Page == Page.NotFound, "guide: later run not found");
        g.Link(On, 11); Check(g.Page == Page.Toast, "guide: found after all");

        // 0.3에서 올라온 사람: 이미 연결돼 있어도 안내를 한 번은 본다
        g = Make(false, false); g.Start(0); g.Link(On, .5); Check(g.Page == Page.Cross, "guide: upgrade sees guide once");

        // 윈도우와 함께 켜질 때는 조용히
        g = Make(false, true, true); g.Start(0); g.Link(On, 1); g.Tick(30); Check(g.Page == Page.None, "guide: quiet at startup");

        // 아이콘 누르기
        g = Make(false); g.Start(0); g.Link(On, 1); g.IconClicked(2); Check(g.Page == Page.Status && g.Due is null, "guide: icon opens status");
        g.Click(Act.Auto, 3); Check(g.Auto && asks.SequenceEqual([Ask.AutoOn]), "guide: switch applies at once");
        g.IconClicked(4); Check(g.Page == Page.None, "guide: icon closes status");
        g.IconClicked(5); g.Away(6); Check(g.Page == Page.None, "guide: outside click closes status");
        g = Make(false, can: false); g.Start(0); g.IconClicked(1); g.Click(Act.Auto, 2); Check(!g.Auto && asks.Count == 0, "guide: no autostart from temp folder");

        // 맥 바꾸기
        g = Make(false); g.Start(0); g.Link(On, 1); g.IconClicked(2); g.Click(Act.Replace, 3);
        Check(g.Page == Page.Pair && g.Replacing && g.Connected && asks.SequenceEqual([Ask.StartReplace]), "guide: replace starts");
        g.Link(new Disconnected("x"), 4); g.Link(On, 5); Check(g.Page == Page.Pair, "guide: old link does not disturb replace");
        g.Click(Act.Close, 6); Check(!g.Replacing && asks.Last() == Ask.StopReplace && g.Page == Page.None, "guide: replace cancelled");
        g.ReplaceLink(On, 7); Check(g.Page == Page.None, "guide: late news after cancel ignored");
        g.IconClicked(8); g.Click(Act.Replace, 9); g.ReplaceLink(new Waiting(), 10); Check(g.Found, "guide: new mac found");
        g.ShowCode("222222", 11); g.ReplaceLink(On, 12); g.CodeEnded(12); Check(g.Page == Page.Cross && !g.Replacing, "guide: replace done");
    }

    static void MotionTests()
    {
        foreach (var damping in new[] { 1f, .72f })
        {
            var s = new Spring(0, .35f, damping) { Target = 1 };
            float top = 0;
            for (int i = 0; i < 180; i++) { s.Step(1 / 60f); top = Math.Max(top, s.Value); }
            Check(s.Settled && s.Value == 1, $"spring {damping} settles");
            Check(damping == 1 ? top <= 1.0001f : top is > 1.01f and < 1.1f, $"spring {damping} overshoot {top}");
        }
        // 도중에 되돌려도 뚝 끊기지 않는다
        var r = new Spring(0) { Target = 1 };
        for (int i = 0; i < 6; i++) r.Step(1 / 60f);
        var before = r.Value; r.Target = 0; r.Step(1 / 60f);
        Check(Math.Abs(r.Value - before) < .1f && r.Value > 0, "spring reverses smoothly");
    }

    static void DrawTests()
    {
        // 시계 옆 아이콘: 가로줄이 픽셀에 꼭 맞아 흐린 줄이 없고, 위아래 화살표가 서로 뒤집은 모양이다
        foreach (var n in new[] { 16, 20, 24, 28, 32, 40, 48 })
        {
            var i = TrayIcon.Draw(n, 0xFFFFFF);
            uint A(int px, int py) => i.Px[py * n + px] >> 24;
            var mid = Enumerable.Range(0, n).Select(py => A(n / 2, py)).ToArray();
            Check(mid.All(v => v is 0 or 255) && mid.Count(v => v == 255) == 2 * Math.Max(1, (int)MathF.Floor(n * .075f + .5f)), $"tray icon {n}: crisp lines");
            Check(Enumerable.Range(0, n * n).All(k => Math.Abs((int)A(k % n, k / n) - (int)A(n - 1 - k % n, n - 1 - k / n)) <= 2), $"tray icon {n}: symmetric");
            Check(Enumerable.Range(0, n).All(k => A(k, 0) < 200 && A(k, n - 1) < 200), $"tray icon {n}: not cut");
        }
        // 칠한 넓이가 맞는지
        var c = new Canvas(40, 40);
        c.Fill(Shape.Round(4.5f, 4.5f, 20, 10, 0), 0xFF0000);
        Check(Math.Abs(c.Px.Sum(p => p >> 24) / 255.0 - 200) < 1.5, "area of a box");
        c.Clear(); c.Fill(Shape.Oval(20, 20, 12), 0x00FF00);
        Check(Math.Abs(c.Px.Sum(p => p >> 24) / 255.0 - Math.PI * 144) < 3, "area of a circle");
        c.Clear(); c.Fill(Shape.Round(-50, -50, 200, 200, 0), 0x123456);
        Check(c.Px.All(p => p == 0xFF123456 || p == 0xFE123456 || (p >> 24) >= 254), "fills past every edge");
        c.Clear(); c.ClipTo(10, 10, 5, 5); c.Fill(Shape.Round(0, 0, 40, 40, 0), 0xFFFFFF);
        Check(c.Px.Count(p => p != 0) == 25, "clip");

        // 단추 글자는 실제 모양 기준으로 가운데(±1픽셀)
        foreach (var label in new[] { "달라요", "같아요", "다음", "확인", "기록 보기", "다시 찾기", "1", "4" })
        {
            var b = new Canvas(280, 96) { Scale = 2 };
            b.TextCenter(label, 70, 24, char.IsAsciiDigit(label[0]) ? 46 : 16, Weight.SemiBold, 0);
            int l = 999, t = 999, R = -1, B = -1;
            for (int i = 0; i < b.Px.Length; i++) if (b.Px[i] >> 24 > 60) { int x = i % 280, y = i / 280; l = Math.Min(l, x); R = Math.Max(R, x); t = Math.Min(t, y); B = Math.Max(B, y); }
            Check(Math.Abs(l - (279 - R)) <= 2, $"'{label}' left {l} right {279 - R}");
            Check(Math.Abs(t - (95 - B)) <= 3, $"'{label}' top {t} bottom {95 - B}");
        }

        // 모든 화면이 여러 배율에서 그려지고, 창을 넘치지 않고, 결국 멈춰서 쉰다
        foreach (var scale in new[] { 1f, 1.25f, 1.5f, 2f })
        {
            var cv = UiCommand.Make(scale);
            var g = UiCommand.NewGuide(true, false);
            var v = new PanelView(g, scale, 9f / 16, false);
            double t = 0;
            Check(!v.Visible, "hidden at first");
            foreach (var (name, act, _) in UiCommand.Story)
            {
                act(g, t);
                UiCommand.Play(v, cv, ref t, .5);
                Check(cv.Px.Any(p => p != 0), $"{name} x{scale} draws");
                Check(cv.Px.Take(cv.W).All(p => p >> 24 < 8), $"{name} x{scale} stays inside");
            }
            g.Click(Act.Done, t);
            UiCommand.Play(v, cv, ref t, 2);
            Check(!v.Visible && !v.Frame(cv, t) && cv.Px.All(p => p == 0), $"closes fully x{scale}");
        }
        foreach (var (name, act) in new (string, Action<Guide>)[]
        {
            ("found", g => g.Link(new Waiting(), 0)), ("cross", g => g.Link(On, 0)), ("where", g => { g.Link(On, 0); g.Click(Act.Next, 0); }), ("notfound", g => g.Tick(60)),
        })
        {
            var cv = UiCommand.Make(1); var g = UiCommand.NewGuide(true, false); var v = new PanelView(g, 1, 9f / 16, false);
            g.Start(0); act(g);
            double t = 0; while (t < 25 && v.Frame(cv, t)) t += 1 / 60.0;
            Check(t is > .5 and < 20, $"{name} comes to rest ({t:0.0}s)");
            var s = new PanelView(g, 1, 9f / 16, true);
            Check(!s.Frame(cv, 0) && cv.Px.Any(p => p != 0), $"{name} without motion: one still picture");
        }

        // 눌렀다 떼야 눌린 것. 밖에서 떼면 취소
        {
            var cv = UiCommand.Make(1); var g = UiCommand.NewGuide(true, false); var v = new PanelView(g, 1, 9f / 16, false);
            double t = 0; g.Start(0); g.ShowCode("194241", 0); v.Frame(cv, 0);
            (int X, int Y) At(float x, float y) => ((int)(PanelView.Room + x), (int)(PanelView.Room + PanelView.MaxHeight - y));
            var yes = At(260, 48); var no = At(90, 48); var off = At(170, 220);
            v.MouseDown(yes.X, yes.Y); Check(v.MouseUp(yes.X, yes.Y) == Act.None, "code page ignores instant press");
            UiCommand.Play(v, cv, ref t, 1.5);
            v.MouseDown(yes.X, yes.Y); Check(v.MouseUp(yes.X, yes.Y) == Act.Yes, "press yes");
            v.MouseDown(no.X, no.Y); Check(v.MouseUp(no.X, no.Y) == Act.No, "press no");
            v.MouseDown(yes.X, yes.Y); Check(v.MouseUp(off.X, off.Y) == Act.None, "released outside");
            v.MouseDown(yes.X, yes.Y); Check(v.MouseUp(no.X, no.Y) == Act.None, "released on another button");
        }

        // 맥 주소 직접 넣기: 숫자와 점만 받고, 주소가 맞을 때만 연결한다
        {
            var asked = new List<Ask>();
            var g = new Guide(true, false, false, true, true, asked.Add);
            g.Start(0); g.Tick(60); g.Click(Act.Address, 61);
            Check(g.Page == Page.Address && g.Due is null, "address: opens from not found and stays");
            foreach (var ch in "19a2.168.0") g.Type(ch, 62);
            g.Click(Act.Connect, 63);
            Check(g.Address == "192.168.0" && !g.AddressOk && asked.Count == 0 && g.Page == Page.Address, "address: unfinished address does nothing");
            g.Type('.', 64); g.Type('7', 64); g.Type('7', 64); g.Type('\b', 64);
            g.Click(Act.Connect, 65);
            Check(g.Address == "192.168.0.7" && asked.SequenceEqual([Ask.Host]) && g.Page == Page.Pair, "address: asks the app and waits for the mac");
            g = UiCommand.NewGuide(false); g.Start(0); g.Address = "10.0.0.5"; g.Click(Act.Address, 1); g.Click(Act.Connect, 2);
            Check(g.Page == Page.Toast, "address: a paired mac is searched again");
        }

        // 더 보기 메뉴: 점 세 개로 열고, 고르거나 바깥을 누르면 닫힌다
        {
            var cv = UiCommand.Make(1); var g = UiCommand.NewGuide(false); var v = new PanelView(g, 1, 9f / 16, false) { Board = UiCommand.Sample(2, Displays.None, true) };
            double t = 0; g.Start(0); g.Link(On, 0); g.IconClicked(0); UiCommand.Play(v, cv, ref t, 1.5);
            var more = v.Pixel(PanelView.Width - 31, 30); var quit = v.Pixel(PanelView.Width - 100, 154); var swap = v.Pixel(100, 400);
            Act Press((int X, int Y) at) { v.MouseDown(at.X, at.Y); var a = v.MouseUp(at.X, at.Y); UiCommand.Play(v, cv, ref t, .6); return a; }
            Check(Press(quit) != Act.Quit, "menu items are not pressable while closed");
            Check(Press(more) == Act.None, "more opens the menu without telling the app");
            Check(Press(swap) == Act.None, "pressing outside only closes the menu");
            Check(Press(more) == Act.None && Press(quit) == Act.Quit, "menu: quit");
        }

        // 한 장 그리는 시간
        {
            var cv = UiCommand.Make(1.5f); var g = UiCommand.NewGuide(true, false); var v = new PanelView(g, 1.5f, 9f / 16, false);
            double t = 0; g.Start(0); g.Link(On, 0); UiCommand.Play(v, cv, ref t, 2);
            var w = Stopwatch.StartNew(); UiCommand.Play(v, cv, ref t, 2);
            var ms = w.Elapsed.TotalMilliseconds / 120;
            Console.WriteLine($"그리는 시간 {ms:0.0}ms/장(배율 150%)");
            Check(ms < 12, $"frame time {ms:0.0}ms");
        }
    }
}
