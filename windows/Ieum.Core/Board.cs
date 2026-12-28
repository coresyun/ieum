namespace Ieum.Core;

/// <summary>모니터 한 대. 위치와 크기는 그 컴퓨터가 쓰는 좌표.</summary>
public sealed record Monitor(int X, int Y, int W, int H, string Name);

/// <summary>한 컴퓨터의 모니터 현황. 맥·윈도우 어느 쪽이든 같은 모양으로 보낸다.</summary>
/// <param name="Edge">상대 컴퓨터가 놓인 쪽: 0 모름 1 왼쪽 2 오른쪽 3 위 4 아래</param>
/// <param name="Active">지금 마우스가 있는 모니터 번호. 상대 컴퓨터에 있으면 None.</param>
/// <param name="Scale">화면 배율(%). 서로 다른 컴퓨터의 크기를 견줄 때 쓴다.</param>
public sealed record Displays(byte Edge, byte Active, ushort Scale, Monitor[] List) : Msg
{
    public const byte None = 0xFF;
    public const int MaxCount = 16, MaxName = 60;
    public bool Same(Displays? o) => o is not null && Edge == o.Edge && Active == o.Active && Scale == o.Scale && List.SequenceEqual(o.List);
}

/// <summary>두 컴퓨터의 모니터를 한 그림에 놓는 계산. 그리기는 하지 않는다. 맥의 Board와 같은 값이 나와야 한다.</summary>
public sealed record Board(Board.Box[] Boxes, double W, double H)
{
    /// <summary>앞에서부터 몇 개가 host(마우스·키보드가 붙은 쪽)의 모니터인지.</summary>
    public int Hosts { get; init; }

    public sealed record Box(double X, double Y, double W, double H, string Name, string Size, bool On, bool Linked);

    /// <summary>host는 마우스·키보드가 붙은 쪽, guest는 넘어가는 쪽. 끊겼으면 away 쪽을 점선으로 그린다. 정보가 없으면 이름만 있는 한 대로 그린다. shift는 guest를 가운데에서 옆으로 민 거리(host 좌표). frame이 있으면 그 대신 guest 전체를 그 자리와 크기(host 좌표)로 놓는다.</summary>
    public static Board Make(Displays? host, Displays? guest, string hostName, string guestName, bool linked, bool hostAway, double shift = 0, (double X, double Y, double W, double H)? frame = null)
    {
        var a = Place(host, hostName); var b = Place(guest, guestName);
        double gap = Math.Max(a.W, b.W) * .07, ax = 0, ay = 0, bx = 0, by = 0;
        if (frame is { } f && host is not null)
        {
            double fx = (f.X - a.X0) * a.K, fy = (f.Y - a.Y0) * a.K, sx = f.W * a.K / b.W, sy = f.H * a.K / b.H;
            b = (b.R.Select(v => (v.X * sx, v.Y * sy, v.W * sx, v.H * sy)).ToArray(), f.W * a.K, f.H * a.K, b.X0, b.Y0, b.K);
            ax = Math.Max(0, -fx); ay = Math.Max(0, -fy); bx = fx + ax; by = fy + ay;
        }
        else switch (host?.Edge ?? 0)
        {
            case 1: ax = b.W + gap; (ay, by) = Along(a.H, b.H, shift); break;
            case 3: ay = b.H + gap; (ax, bx) = Along(a.W, b.W, shift); break;
            case 4: by = a.H + gap; (ax, bx) = Along(a.W, b.W, shift); break;
            default: bx = a.W + gap; (ay, by) = Along(a.H, b.H, shift); break;
        }
        var onHost = !linked ? !hostAway : host is not null && host.Active != Displays.None;
        var boxes = new List<Box>();
        Add(host, a.R, hostName, ax, ay, onHost, linked || !hostAway);
        Add(guest, b.R, guestName, bx, by, !onHost, linked || hostAway);
        return new([.. boxes], Math.Max(ax + a.W, bx + b.W), Math.Max(ay + a.H, by + b.H)) { Hosts = a.R.Length };

        void Add(Displays? d, (double X, double Y, double W, double H)[] p, string name, double ox, double oy, bool on, bool alive)
        {
            var active = d is not null && d.Active < d.List.Length ? d.Active : 0;      // 모르면 첫 번째로 본다
            for (int i = 0; i < p.Length; i++)
            {
                var m = d?.List[i];
                boxes.Add(new(ox + p[i].X, oy + p[i].Y, p[i].W, p[i].H, m is null || m.Name.Length == 0 ? name : m.Name,
                    !alive ? "연결 안 됨" : m is null ? "" : $"{m.W}×{m.H}", on && alive && i == active, alive));
            }
        }
    }

    static ((double X, double Y, double W, double H)[] R, double W, double H, double X0, double Y0, double K) Place(Displays? d, string name)
    {
        var k = 100.0 / Math.Max(d?.Scale ?? 100, (ushort)1);
        var l = d?.List ?? [new Monitor(0, 0, 1920, 1080, name)];
        double x0 = l.Min(m => m.X), y0 = l.Min(m => m.Y);
        var r = l.Select(m => ((m.X - x0) * k, (m.Y - y0) * k, m.W * k, m.H * k)).ToArray();
        return (r, r.Max(v => v.Item1 + v.Item3), r.Max(v => v.Item2 + v.Item4), x0, y0, k);
    }

    /// <summary>맞닿은 변을 따라 두 상자의 시작 자리. 맞닿은 부분이 짧은 쪽의 1/4은 남게 한다.</summary>
    static (double, double) Along(double a, double b, double shift)
    {
        double most = (a + b) / 2 - Math.Min(a, b) / 4, from = -a / 2, to = Math.Clamp(shift, -most, most) - b / 2, first = Math.Min(from, to);
        return (from - first, to - first);
    }
}
