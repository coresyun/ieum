namespace Ieum.Core.Ui;

/// <summary>시계 옆 화살표 아이콘(↔). 작은 크기에서도 흐려지지 않게 가로줄을 픽셀에 꼭 맞춘다.</summary>
public static class TrayIcon
{
    public static Canvas Draw(int n, uint rgb)
    {
        static float Snap(float v) => MathF.Floor(v + .5f);
        var c = new Canvas(n, n);
        float w = Math.Max(1, Snap(n * .075f)), h = Snap(n * .25f), e = Snap(n / 16f), y = Snap(n * .31f - w / 2) + w / 2;
        float q = w == 1 ? .5f : w * .71f, d = w == 1 ? 1.25f : w;       // 촉 끝이 들어가는 깊이, 촉의 굵기
        Arrow(y, false); Arrow(n - y, true);
        return c;

        void Arrow(float at, bool right)
        {
            float X(float v) => right ? n - v : v;
            c.Fill(new Shape().Move(X(e + q), at - w / 2).Line(X(n - e), at - w / 2).Line(X(n - e), at + w / 2).Line(X(e + q), at + w / 2), rgb);
            float a = d / (2 * MathF.Sqrt(2)), o = d / MathF.Sqrt(2), tip = e + q, end = tip + h;
            c.Fill(new Shape().Move(X(end - a), at - h - a).Line(X(tip - o), at).Line(X(end - a), at + h + a)
                .Line(X(end + a), at + h - a).Line(X(tip + o), at).Line(X(end + a), at - h + a), rgb);
        }
    }
}
