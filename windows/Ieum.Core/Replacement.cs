namespace Ieum.Core;

/// <summary>지금 연결은 그대로 둔 채 새 맥과 숫자 확인을 하고, 다 끝난 뒤에만 갈아탄다.</summary>
public sealed class Replacement
{
    readonly Session side;
    int over;

    public event Action<LinkState>? StateChanged;
    public event Action<string, Action<bool>>? PairCode;
    public event Action? PairEnded;

    public Replacement(Identity id, SessionOptions options, Session main)
    {
        var found = new PeerStore(null);
        side = new Session(id, found, options);
        side.PairCode += (code, reply) => PairCode?.Invoke(code, reply);
        side.PairEnded += () => { if (Volatile.Read(ref over) == 0) PairEnded?.Invoke(); };      // 성공했으면 갈아탄 소식 하나로 끝낸다
        side.StateChanged += s =>
        {
            if (s is Connected && Interlocked.Exchange(ref over, 1) == 0)
                _ = Task.Run(() => { side.Stop(); main.Adopt(found.Peer!); StateChanged?.Invoke(s); });
            else if (Volatile.Read(ref over) == 0) StateChanged?.Invoke(s);
        };
    }

    /// <summary>직접 넣은 맥 주소(Session.Manual).</summary>
    public System.Net.IPAddress? Manual { set => side.Manual = value; }

    public void Start() { Log.Write("새 기기", "찾기 시작"); side.Start(); }

    /// <summary>그만 찾는다. 이미 갈아타는 중이면 아무것도 하지 않는다.</summary>
    public void Cancel() { if (Interlocked.Exchange(ref over, 1) == 0) Task.Run(side.Stop); }
}
