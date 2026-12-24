using System.Net;
using Ieum.Core;

namespace Ieum.Probe;

/// <summary>맥에서 윈도우 역할을 대신한다. 상태와 받은 메시지를 한 줄씩 찍는다.</summary>
static class PeerCommand
{
    static string? Arg(string[] a, string name) { var i = Array.IndexOf(a, name); return i >= 0 && i + 1 < a.Length ? a[i + 1] : null; }
    static void Print(string s) { lock (Console.Out) { Console.WriteLine(s); Console.Out.Flush(); } }

    public static int Discover(string[] a)
    {
        var id = Identity.LoadOrCreate(Path.Combine(Arg(a, "--data")!, "identity.bin"), new PlainProtector());
        var found = Discovery.FindAsync(id.DeviceId, null, null, int.Parse(Arg(a, "--udp-port")!), TimeSpan.FromSeconds(1.5), default, IPAddress.Loopback).Result;
        Print(found is null ? "NONE" : $"FOUND {found}");
        return 0;
    }

    public static int Peer(string[] a)
    {
        var data = Arg(a, "--data")!;
        Log.Start(data);
        var id = Identity.LoadOrCreate(Path.Combine(data, "identity.bin"), new PlainProtector());
        var peers = new PeerStore(Path.Combine(data, "peer.json"));
        var s = new Session(id, peers, new SessionOptions
        {
            Host = Arg(a, "--host"), TcpPort = int.Parse(Arg(a, "--port") ?? "47821"), Name = "test-win",
            Version = byte.Parse(Arg(a, "--version") ?? "1"),
        });
        s.PairCode += (code, reply) => { Print("PAIRCODE " + code); if (Arg(a, "--pair") is { } p) reply(p == "yes"); };
        var replacing = false;
        var router = new InputRouter(new TextSink(t => Print("SINK " + t)));
        s.MsgReceived += router.Handle;
        s.MsgReceived += m => { if (m is ClipText c) Print($"MSG ClipText {c.Text.Length}"); };
        s.MsgReceived += m => { if (m is Displays d) Print($"MSG Displays edge={d.Edge} active={d.Active} count={d.List.Length}"); if (m is Shift h) Print($"MSG Shift {h.Value}"); if (m is Place q) Print($"MSG Place {q.X} {q.Y} {q.W} {q.H}"); };
        // 파일: 맥이 끌고 온 것은 바로 놓은 셈 치고 받고(--take 폴더), 이쪽 파일은 맥에 끌어다 준다(--give 경로)
        var sender = new FileSender(s.Send);
        var receiver = Arg(a, "--take") is { } take ? new FileReceiver(take, s.Send) : null;
        if (receiver is not null) receiver.Changed += c => Print($"COPY {c.Phase} {c.Files} {c.Done}/{c.Total} {c.Why}");
        s.MsgReceived += m =>
        {
            if (m is not FileMsg) return;
            sender.Handle(m); receiver?.Handle(m);
            if (m is CanFiles && Arg(a, "--give") is { } give && sender.Make(give.Split('|')) is { } mine) s.Send(mine);
            if (m is DragOffer o && receiver is not null)
            {
                var j = receiver.Plan(o);
                receiver.Start(j);
                Task.Run(() => { j.Ended.WaitOne(); Print($"TOOK {j.Ok} {string.Join("|", j.Paths)}"); });
            }
            if (m is DragOffer && a.Contains("--cancel-soon")) { Thread.Sleep(150); receiver?.Cancel(); }
        };
        s.StateChanged += st =>
        {
            Print(st switch { Connected c => "STATE connected " + c.PeerName, Disconnected d => "STATE disconnected " + d.Reason, _ => "STATE " + st.GetType().Name.ToLowerInvariant() });
            if (st is Disconnected) { router.ReleaseAll(); sender.Stop(); receiver?.Lost(); }
            if (st is not Connected) return;
            if (!a.Contains("--old") && !a.Contains("--v6")) s.Send(new CanPlace());      // 0.7부터 자리를 통째로 받는다
            s.Send(new ScreenInfo(1080, 1920));
            if (receiver is not null || a.Contains("--give")) s.Send(new CanFiles());
            if (!a.Contains("--old")) s.Send(new Displays(0, 0, 100, [new(0, 0, 1080, 1920, "윈도우 1"), new(1080, 0, 1920, 1080, "윈도우 2")]));
            if (a.Contains("--later")) s.SendRaw(c => c.Seal([0x55, 1, 2, 3]));      // 다음 버전에서 생길 소식
            if (Arg(a, "--replace-port") is not null && !replacing) 
            {
                replacing = true;
                var n = new Replacement(id, new SessionOptions { Host = Arg(a, "--host"), TcpPort = int.Parse(Arg(a, "--replace-port")!), Name = "test-win" }, s);
                n.PairCode += (code, reply) => { Print("NEWCODE " + code); reply(true); };
                n.PairEnded += () => Print("NEWEND");
                n.Start();
            }
            if (Arg(a, "--say") is { } text) s.Send(new ClipText(text));
            switch (Arg(a, "--bad-frame"))
            {
                case "oversize": s.SendRaw(_ => [0xFF, 0xFF, 0xFF, 0x7F, 0, 0, 0, 0]); break;
                case "garbage": s.SendRaw(c => c.Seal([0x7F, 1, 2, 3])); break;
                case "replay": s.SendRaw(c => { var f = c.Seal(Wire.Encode(new Ping(1))); return [.. f, .. f]; }); break;
            }
        };
        s.Start();
        if (Arg(a, "--exit-after-connect") is { } sec) { Thread.Sleep(TimeSpan.FromSeconds(double.Parse(sec))); s.Stop(); return 0; }
        Thread.Sleep(Timeout.Infinite);
        return 0;
    }
}
