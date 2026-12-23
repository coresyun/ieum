using Ieum.Core;

namespace Ieum.Core.Ui;

/// <summary>파일을 받는 동안 시계 옆에 뜨는 알림. 1초 안에 끝나면 뜨지 않는다.</summary>
public sealed class CardView(float scale, bool still = false)
{
    public const float Width = 348, Height = 92, Room = 30, Gap = 12;
    const uint Ink = 0x1D1D1F, Gray = 0x6E6E73, Blue = 0x0071E3, Track = 0xE8E8ED, White = 0xFFFFFF;
    const float CloseX = 323.5f, CloseY = 26.5f;

    public static (int W, int H) PixelSize(float scale) => ((int)MathF.Ceiling((Width + Room + Gap) * scale), (int)MathF.Ceiling((Height + Room + Gap) * scale));

    CopyState state, shown;
    double since = -1, hideAt = -1, now = -1;
    bool want, closed;                          // closed: 사용자가 ✕로 닫음(이번 복사에는 다시 띄우지 않는다)
    Spring open = new(0, .3f);

    /// <summary>진행 중에 ✕를 누름.</summary>
    public Action? Cancel;
    public bool Visible => want || open.Value > 0;
    /// <summary>다음에 살펴볼 시각(뜰 때, 저절로 닫힐 때).</summary>
    public double? Due => want ? hideAt >= 0 ? hideAt : null : state.Phase == CopyPhase.Busy && !closed ? since + 1 : null;

    public void Set(CopyState s, double t)
    {
        var was = state.Phase;
        state = s;
        switch (s.Phase)
        {
            case CopyPhase.Busy: if (was != CopyPhase.Busy) { since = t; want = closed = false; hideAt = -1; } break;
            case CopyPhase.Done: if (want) hideAt = t + 3; break;                // 떠 있었을 때만 알린다
            case CopyPhase.Failed: want = true; hideAt = t + 8; break;           // 실패는 늘 알린다
            default: want = false; hideAt = -1; break;
        }
        if (want) shown = s;
    }

    public void Tick(double t)
    {
        if (!want && !closed && state.Phase == CopyPhase.Busy && t >= since + 1) { want = true; shown = state; }
        if (want && hideAt >= 0 && t >= hideAt) { want = false; hideAt = -1; }
    }

    /// <summary>창 안의 픽셀 자리를 누름.</summary>
    public void Click(int px, int py)
    {
        float x = px / scale - Room, y = py / scale - Room;
        if (!want || shown.Phase == CopyPhase.Done || MathF.Abs(x - CloseX) > 18 || MathF.Abs(y - CloseY) > 18) return;
        if (state.Phase == CopyPhase.Busy) Cancel?.Invoke();
        want = false; closed = true; hideAt = -1;
    }

    /// <summary>전체 크기에 맞는 단위 하나로 둘 다 적는다.</summary>
    public static string Sizes(ulong total, ulong done)
    {
        var (unit, name) = total >= 1 << 30 ? (1 << 30, "GB") : total >= 1 << 20 ? (1 << 20, "MB") : (1 << 10, "KB");
        string N(ulong v) => name == "GB" ? ((double)v / unit).ToString("0.0", System.Globalization.CultureInfo.InvariantCulture) : Math.Ceiling((double)v / unit).ToString("0");
        return $"{N(total)}{name} 중 {N(Math.Min(done, total))}{name}";
    }

    static string Reason(CopyFailure why) => why switch
    {
        CopyFailure.Space => "저장할 공간이 부족해요.",
        CopyFailure.Read => "읽을 수 없는 파일이 있어요.",
        CopyFailure.Write => "놓은 곳에 저장할 수 없어요.",
        _ => "연결이 끊겼어요. 다시 끌어다 놓아 주세요.",
    };

    /// <summary>한 장 그린다. 더 움직일 것이 있으면 true.</summary>
    public bool Frame(Canvas c, double t)
    {
        var dt = now < 0 ? 1f / 60 : (float)Math.Clamp(t - now, 0, .034);
        now = t;
        Tick(t);
        open.Target = want ? 1 : 0;
        if (still) open.Jump(open.Target); else open.Step(dt);
        c.Clear();
        if (open.Value <= .001f && !want) { open.Jump(0); return false; }
        var s = shown;
        c.Scale = scale; c.X = Room * scale; c.Y = Room * scale;
        c.Alpha = Math.Clamp(open.Value, 0, 1);
        c.Offset(0, 8 * (1 - open.Value));
        c.Shadow(0, 8, Width, Height, 16, 24, .16f, 8);
        c.Fill(Shape.Round(-.5f, -.5f, Width + 1, Height + 1, 16.5f), 0x000000, .08f);
        c.Fill(Shape.Round(0, 0, Width, Height, 16), White);
        var busy = s.Phase == CopyPhase.Busy;
        string title, sub;
        if (s.Phase == CopyPhase.Failed) { (title, sub) = ("복사를 멈췄어요", Reason(s.Why)); c.Icon("warn", 36, 46, 42, Ink); }
        else if (s.Phase == CopyPhase.Done) { (title, sub) = ("복사했어요", $"파일 {s.Files}개"); c.Icon("check", 36, 46, 42, Blue); }
        else
        {
            (title, sub) = (s.Files > 0 ? $"파일 {s.Files}개 복사하는 중" : "복사하는 중", s.Total > 0 ? Sizes(s.Total, s.Done) : "준비하고 있어요");
            c.Icon("doc", 35, 46, 34, Blue);
        }
        float x = busy ? 66 : 68, top = busy ? 19 : 26;
        c.TextMiddle(title, x, top + 10, 15, Weight.Bold, Ink);
        c.TextMiddle(sub, x, top + 31, 13, Weight.Medium, Gray);
        if (busy)
        {
            const float w = 237;
            var part = s.Total > 0 ? Math.Min(1f, (float)((double)s.Done / s.Total)) : 0;
            c.Fill(Shape.Round(66, 68, w, 5, 2.5f), Track);
            if (part > 0) c.Fill(Shape.Round(66, 68, Math.Max(5, w * part), 5, 2.5f), Blue);
        }
        if (s.Phase != CopyPhase.Done) c.Icon("xmark", CloseX, CloseY, 13, Gray);
        return !open.Settled || open.Value != open.Target;
    }

    /// <summary>끌고 있는 파일 그림(마우스 옆에 따라다닌다).</summary>
    public static Canvas DragImage(float scale)
    {
        var n = (int)MathF.Ceiling(40 * scale);
        var c = new Canvas(n, n) { Scale = scale };
        c.Icon("doc", 20, 20, 34, Blue);
        return c;
    }
}
