namespace Ieum.Core;

/// <summary>네트워크가 고르지 않아 마우스 이동이 한참 안 오다 한꺼번에 몰려 닿을 때, 그것을 원래 간격으로 펴서 넘긴다.
/// 끊겼던 만큼만 늦추고(가장 길게 50ms), 2초 동안 열 번 넘게 몰려 닿지 않으면 바로 넘긴다. 고른 네트워크에서는 아무것도 늦추지 않는다.
/// 이동이 아닌 것(버튼·키·휠 등)은 앞선 이동 바로 뒤에 넘겨 순서를 지킨다.
/// Push는 받는 스레드에서, Pump는 시간 맞춰 깨어나는 스레드에서 부른다. deliver는 한 번에 한 스레드에서만 불린다.</summary>
public sealed class Smoother(Action<Msg> deliver, Action? wake = null)
{
    public const double Cap = 0.050, Window = 2.0;
    /// <summary>창 안에서 이만큼은 몰려 닿아야 고르지 않은 네트워크로 본다. 고른 네트워크에서 어쩌다 한 번 끊긴 것까지 펴면 포인터가 손보다 늦게 따라온다.</summary>
    public const int Often = 10;
    const double Fresh = 0.004;                     // 이보다 촘촘히 닿으면 몰려 닿은 것으로 본다
    readonly object gate = new();
    readonly Queue<(Msg Msg, double Due)> queue = new();
    readonly Queue<(double At, double Need)> needs = new();
    double step = 0.007;                            // 맥이 이동을 보내는 간격(재면서 맞춘다)
    readonly Queue<double> recent = new();
    double lastArrival, lastDue, delay, hole;
    int run;
    // 점검용 숫자
    int held, o50, o100, o250;
    double delayMax, outLast, outMax;

    /// <summary>받은 것을 넣는다. 늦출 것이 없으면 그 자리에서 넘긴다.</summary>
    public void Push(Msg m, double now)
    {
        var first = false;
        lock (gate)
        {
            if (m is Enter) { Flush(now); lastArrival = lastDue = delay = hole = 0; run = 0; needs.Clear(); recent.Clear(); held = o50 = o100 = o250 = 0; delayMax = outLast = outMax = 0; }
            if (m is Leave) Flush(now);             // 돌아갈 때는 기다리지 않는다
            var due = m is MouseMove ? Due(now) : Math.Max(lastDue, now);
            lastDue = due;
            if (queue.Count == 0 && due <= now) { Out(m, now); return; }
            first = queue.Count == 0;
            queue.Enqueue((m, due));
            if (m is MouseMove) held++;
        }
        if (first) wake?.Invoke();
    }

    /// <summary>때가 된 것을 넘긴다. 다음에 깨어날 시각을 돌려준다(없으면 null).</summary>
    public double? Pump(double now)
    {
        lock (gate)
        {
            while (queue.Count > 0 && queue.Peek().Due <= now) Out(queue.Dequeue().Msg, now);
            return queue.Count > 0 ? queue.Peek().Due : null;
        }
    }

    /// <summary>연결이 끊김: 기다리던 것을 버린다.</summary>
    public void Clear() { lock (gate) { queue.Clear(); lastArrival = lastDue = delay = hole = 0; run = 0; needs.Clear(); recent.Clear(); } }

    /// <summary>점검 줄에 붙일 숫자: 늦춘 이동 수, 늦춘 시간의 최대, 펴고 난 뒤 이동 사이 간격.</summary>
    public string Report() { lock (gate) return $"보정 늦춘 이동 {held}, 늦춤 최대 {delayMax * 1000:0}ms · 움직인 간격 50ms {o50}, 100ms {o100}, 250ms {o250}, 최대 {outMax * 1000:0}ms"; }

    /// <summary>이 이동을 넘길 시각. 몰려 닿는 일이 있었으면 앞의 이동에서 한 박자 뒤로 잡아, 한꺼번에 닿은 것을 차례로 편다.
    /// 그렇게 생긴 여유(늦춤)가 다음 끊김 동안 포인터를 계속 움직이게 한다.</summary>
    double Due(double now)
    {
        var gap = lastArrival > 0 ? now - lastArrival : 1;
        lastArrival = now;
        if (gap > Cap + step * 2) { recent.Clear(); run = 1; hole = 0; }       // 손을 멈췄다 다시 움직임
        else if (gap < Fresh)
        {
            // 둘이 붙어 닿는 일은 고른 네트워크에서도 흔하다. 셋째부터 몰린 것으로 치고, 그 앞의 끊김만큼 늦출 수 있게 한다
            if (++run == 3 && hole >= 0.008) needs.Enqueue((now, Math.Min(hole, Cap)));
        }
        else { run = 1; hole = Math.Max(0, gap - step); }
        // 보내는 박자: 최근 이동이 닿은 시각으로 잰다(끊김과 몰림이 섞여도 평균은 맞는다)
        recent.Enqueue(now);
        if (recent.Count > 64) recent.Dequeue();
        if (recent.Count >= 16) step = Math.Clamp((now - recent.Peek()) / (recent.Count - 1), 0.004, 0.016);
        while (needs.Count > 0 && now - needs.Peek().At > Window) needs.Dequeue();
        delay = 0;
        if (needs.Count >= Often) foreach (var n in needs) delay = Math.Max(delay, n.Need);
        if (delay > delayMax) delayMax = delay;
        if (delay == 0) return Math.Max(now, lastDue);                          // 고른 네트워크: 그대로 넘긴다
        var ahead = lastDue - now;                                              // 지금 쌓여 있는 여유
        var pace = ahead > delay + step ? step * 0.6 : ahead < delay - step ? step * 1.15 : step;   // 여유가 넘치면 조금 빨리, 모자라면 조금 천천히
        return Math.Max(now, lastDue + pace);
    }

    void Flush(double now) { while (queue.Count > 0) Out(queue.Dequeue().Msg, now); lastDue = now; }

    void Out(Msg m, double now)
    {
        if (m is MouseMove)
        {
            var g = now - outLast;
            if (outLast > 0 && g < 1)
            {
                if (g > outMax) outMax = g;
                if (g >= 0.25) o250++; else if (g >= 0.1) o100++; else if (g >= 0.05) o50++;
            }
            outLast = now;
        }
        deliver(m);
    }
}
