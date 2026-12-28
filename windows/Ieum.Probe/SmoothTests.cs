using Ieum.Core;

namespace Ieum.Probe;

/// <summary>마우스 이동 펴기(Smoother)를 흉내 낸 네트워크로 잰다. 맥은 7ms마다 이동을 보내고, 네트워크가 하나하나를 다르게 늦춘다.</summary>
static class SmoothSim
{
    /// <summary>Wi-Fi로 붙은 맥에서 공유기까지 잰 왕복 시간(ms) 27개(2026-12-28).</summary>
    static readonly double[] Wifi = [3.1, 10.5, 3.1, 7.1, 5.8, 14.7, 2.4, 29.9, 10.2, 28.5, 11.1, 5.7, 10.5, 63.9, 3.2, 4.6, 8.3, 7.1, 3.1, 7.2, 16.3, 4.7, 11.2, 6.3, 14.0, 3.1, 3.4];

    public sealed record Result(int Frames, int Frozen, double GapMax, int Jump, double LateAvg, double LateMax);

    /// <summary>kind: 0 유선(0.9~1.4ms), 1 고르지 않은 Wi-Fi, 2 거기에 가끔 200ms 넘게 튐, 3 유선인데 0.5초쯤마다 한 번 10~50ms 끊김.</summary>
    public static (Result Before, Result After) Run(int kind, double seconds = 30, int seed = 7)
    {
        var rnd = new Random(seed);
        int n = (int)(seconds / 0.007);
        double[] send = new double[n], arrive = new double[n];
        for (int i = 0; i < n; i++)
        {
            var d = kind is 0 or 3 ? 0.9 + rnd.NextDouble() * 0.5 : Wifi[rnd.Next(Wifi.Length)];
            if (kind == 3 && rnd.Next(70) == 0) d = 10 + rnd.Next(40);
            if (kind == 2 && rnd.Next(400) == 0) d = 200 + rnd.Next(40);
            send[i] = 1 + i * 0.007;
            arrive[i] = Math.Max(i > 0 ? arrive[i - 1] : 0, send[i] + d / 1000);      // TCP라 순서대로 닿는다
        }
        var shown = new double[n];
        int at = 0;
        var s = new Smoother(m => { if (m is MouseMove v) shown[v.X] = now; });
        s.Push(new Enter(0, 0), 0.5);
        for (int i = 0; i < n; i++)
        {
            // 0.5ms마다 깨어나는 시계를 흉내 낸다
            while (now + 0.0005 < arrive[i]) { now += 0.0005; s.Pump(now); }
            now = arrive[i]; s.Pump(now); s.Push(new MouseMove((ushort)i, 0), now);
        }
        for (int k = 0; k < 400; k++) { now += 0.0005; s.Pump(now); }
        _ = at;
        return (Measure(send, arrive), Measure(send, shown));
    }
    static double now;

    /// <summary>화면(60Hz) 한 장마다 포인터가 몇 칸 나아갔는지 본다. 고르게 움직이면 장마다 2~3칸이다.</summary>
    static Result Measure(double[] send, double[] shown)
    {
        const double frame = 1 / 60.0;
        double start = shown[0], end = shown[^1], gapMax = 0, late = 0, lateMax = 0;
        int frames = (int)((end - start) / frame), frozen = 0, jump = 0, i = 0;
        for (int f = 0; f < frames; f++)
        {
            int c = 0;
            while (i < shown.Length && shown[i] < start + (f + 1) * frame) { i++; c++; }
            if (c == 0) frozen++;
            if (c > jump) jump = c;
        }
        for (int k = 0; k < shown.Length; k++)
        {
            if (k > 0) gapMax = Math.Max(gapMax, shown[k] - shown[k - 1]);
            late += shown[k] - send[k]; lateMax = Math.Max(lateMax, shown[k] - send[k]);
        }
        return new(frames, frozen, gapMax * 1000, jump, late / shown.Length * 1000, lateMax * 1000);
    }

    public static int Print()
    {
        string[] names = ["유선(고른 네트워크)", "고르지 않은 Wi-Fi", "고르지 않은 Wi-Fi + 가끔 200ms 튐", "유선 + 0.5초쯤마다 한 번 끊김"];
        for (int k = 0; k < 4; k++)
        {
            var (b, a) = Run(k);
            Console.WriteLine($"[{names[k]}] 화면 {b.Frames}장(30초)");
            foreach (var (t, r) in new[] { ("보정 전", b), ("보정 후", a) })
                Console.WriteLine($"  {t}: 포인터가 멈춘 장 {r.Frozen} · 이동 사이 가장 긴 틈 {r.GapMax:0}ms · 한 장에 가장 크게 뛴 칸 {r.Jump} · 손보다 늦음 평균 {r.LateAvg:0.0}ms, 최대 {r.LateMax:0}ms");
        }
        return 0;
    }
}

static partial class SelfTest
{
    static void SmoothTests()
    {
        // 고른 네트워크에서는 아무것도 늦추지 않는다
        var (b, a) = SmoothSim.Run(0);
        Check(a.Frozen == b.Frozen && Math.Abs(a.LateAvg - b.LateAvg) < 0.01 && Math.Abs(a.LateMax - b.LateMax) < 0.01, $"smooth: steady network untouched {b} {a}");
        // 고르지 않은 Wi-Fi: 멈춘 장이 절반 아래로 줄고, 늦추는 것은 정한 한도를 넘지 않는다
        (b, a) = SmoothSim.Run(1);
        Check(b.Frozen > 20 && a.Frozen * 2 < b.Frozen && a.Jump < b.Jump, $"smooth: wifi freezes cut {b} {a}");
        Check(a.LateMax <= b.LateMax + Smoother.Cap * 1000 + 1, $"smooth: delay bounded {b.LateMax} {a.LateMax}");

        // 고른 네트워크에서 어쩌다 한 번 끊기는 것은 펴지 않는다(펴면 포인터가 손보다 늦게 따라온다)
        (b, a) = SmoothSim.Run(3);
        Check(a.LateAvg < b.LateAvg + 5, $"smooth: occasional hiccups on a steady network are left alone {b} {a}");

        // 순서: 버튼은 앞선 이동 뒤에, 돌아갈 때는 기다리지 않고 모두 넘긴다
        var got = new List<Msg>();
        var woke = 0;
        var s = new Smoother(got.Add, () => woke++);
        s.Push(new Enter(1, 1), 0);
        // 고르지 않은 네트워크로 보일 만큼 먼저 몰려 닿게 한다
        for (int k = 0; k < Smoother.Often; k++) { var t0 = 0.1 + k * 0.05; s.Push(new MouseMove(0, 0), t0); for (int j = 0; j < 3; j++) s.Push(new MouseMove(0, 0), t0 + 0.030); }
        s.Pump(0.9); got.Clear(); got.Add(new Enter(1, 1)); woke = 0;
        s.Push(new MouseMove(1, 0), 1.000);
        Check(got.Count == 2 && woke == 0, "smooth: first move goes straight through");
        // 40ms 끊겼다가 여섯 개가 한꺼번에 닿음
        for (ushort i = 2; i <= 7; i++) s.Push(new MouseMove(i, 0), 1.040);
        s.Push(new Button(1, true), 1.040);
        Check(got.Count is 3 or 4 && woke == 1, $"smooth: burst is held {got.Count} {woke}");
        var next = s.Pump(1.040);
        Check(next is > 1.040 and < 1.060, $"smooth: next wake {next}");
        s.Pump(1.065);
        Check(got.Count is > 3 and < 9 && !got.OfType<Button>().Any(), $"smooth: spread out {got.Count}");
        s.Pump(1.100);
        Check(got.Count == 9 && got[^1] is Button && got.OfType<MouseMove>().Select(m => (int)m.X).SequenceEqual(Enumerable.Range(1, 7)), "smooth: all delivered in order, button last");
        for (ushort i = 8; i <= 12; i++) s.Push(new MouseMove(i, 0), 1.150);
        Check(got.Count < 14, "smooth: next burst is held too");
        s.Push(new Leave(), 1.151);
        Check(got.Count == 15 && got[^1] is Leave && s.Pump(1.151) is null, "smooth: leave flushes");
        Check(s.Report().StartsWith("보정 늦춘 이동 "), "smooth: report");
        // 손을 멈췄다 움직일 때 둘이 붙어 닿는 것은 늦추지 않는다
        got.Clear();
        s.Push(new Enter(1, 1), 2);
        s.Push(new MouseMove(1, 0), 2.000); s.Push(new MouseMove(2, 0), 2.030); s.Push(new MouseMove(3, 0), 2.0305); s.Push(new MouseMove(4, 0), 2.038);
        Check(got.Count == 5, $"smooth: a pair after a pause is not a burst {got.Count}");
        // 끊기면 기다리던 것을 버린다
        for (ushort i = 5; i <= 12; i++) s.Push(new MouseMove(i, 0), 2.090);
        s.Clear();
        Check(s.Pump(3) is null, "smooth: clear drops the queue");
    }
}
