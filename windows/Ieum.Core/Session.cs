using System.Buffers.Binary;
using System.Net;
using System.Net.Sockets;
using System.Runtime.CompilerServices;
using System.Security.Cryptography;
using System.Threading.Channels;

[assembly: InternalsVisibleTo("Ieum.Probe")]

namespace Ieum.Core;

public abstract record LinkState;
public sealed record Searching : LinkState;
/// <summary>맥을 찾았고, 맥에서 "새 기기 연결…"을 누르기를 기다림.</summary>
public sealed record Waiting : LinkState;
public sealed record Connected(string PeerName) : LinkState;
public sealed record Disconnected(string Reason) : LinkState;
public sealed record Failed(string Reason) : LinkState;

public sealed class SessionOptions
{
    /// <summary>정하면 찾지 않고 이 주소로만 건다(시험용).</summary>
    public string? Host { get; init; }
    public int TcpPort { get; init; } = 47821;
    public int UdpPort { get; init; } = 47822;
    public string Name { get; init; } = Environment.MachineName;
    /// <summary>찾을 때 건너뛸 맥(지금 연결된 맥).</summary>
    public byte[]? Skip { get; init; }
    internal byte Version { get; init; } = Wire.Version;
}

/// <summary>맥으로 걸고, 확인하고, 끊기면 다시 건다. 이벤트는 백그라운드에서 온다.</summary>
public sealed class Session(Identity id, PeerStore peers, SessionOptions o)
{
    public event Action<LinkState>? StateChanged;
    /// <summary>사용자가 직접 넣은 맥 주소. 맥이 다른 공유기 대역에 있으면 찾는 신호가 닿지 않으므로 이 주소에도 묻는다.</summary>
    public IPAddress? Manual { get; set; }
    public event Action<Msg>? MsgReceived;
    /// <summary>숫자를 보여 주고 사용자의 답을 돌려 달라는 요청.</summary>
    public event Action<string, Action<bool>>? PairCode;
    /// <summary>숫자 확인이 끝남(성공·거절·끊김 모두).</summary>
    public event Action? PairEnded;

    sealed class LinkException(string reason) : Exception(reason);

    static readonly double[] Backoff = [0.5, 1, 2, 4, 5];
    readonly CancellationTokenSource stop = new();
    readonly SemaphoreSlim wake = new(0, 1);
    Channel<object>? outgoing;
    CancellationTokenSource? current, looking;
    Task? loop;
    LinkState? last;
    int fails;
    string? lastLogged;

    public void Start() => loop ??= Task.Run(RunAsync);

    public void Stop()
    {
        outgoing?.Writer.TryWrite(new Bye(3));
        outgoing?.Writer.TryComplete();
        stop.CancelAfter(150);
        try { loop?.Wait(1500); } catch (AggregateException) { }
    }

    public void Send(Msg m)
    {
        if (m is ClipText c && System.Text.Encoding.UTF8.GetByteCount(c.Text) > Wire.MaxClip) return;
        outgoing?.Writer.TryWrite(m);
    }

    internal void SendRaw(Func<FrameCipher, byte[]> make) => outgoing?.Writer.TryWrite(make);

    /// <summary>새로 확인을 마친 맥으로 갈아탄다.</summary>
    public void Adopt(Peer p)
    {
        peers.Save(p);
        Log.Write("새 기기", "갈아탐");
        foreach (var c in new[] { looking, current }) try { c?.Cancel(); } catch (ObjectDisposedException) { }      // 옛 맥을 찾던 것까지 멈춘다
        RetryNow();
    }

    /// <summary>기다리는 간격을 처음으로 되돌리고 바로 다시 건다(잠자기에서 깨어났을 때).</summary>
    public void RetryNow()
    {
        fails = 0;
        try { wake.Release(); } catch (SemaphoreFullException) { }
    }

    /// <summary>확인을 마친 맥이 아직 없음(처음 연결 전).</summary>
    public bool NeedsPairing => peers.Peer is null;

    void Report(LinkState s)
    {
        if (s == last) return;                       // 같은 이유로 계속 실패할 때 한 번만 알린다
        last = s;
        if (s is Disconnected d && d.Reason != lastLogged) Log.Write("끊김", lastLogged = d.Reason);
        else if (s is Connected) lastLogged = null;
        StateChanged?.Invoke(s);
    }

    async Task RunAsync()
    {
        var ct = stop.Token;
        Report(new Searching());
        while (!ct.IsCancellationRequested)
        {
            var pairing = NeedsPairing;
            try
            {
                var none = true;
                using var round = CancellationTokenSource.CreateLinkedTokenSource(ct);
                looking = round;
                await foreach (var ep in CandidatesAsync(pairing, round.Token)) { none = false; if (await TryAsync(ep, pairing, ct)) break; }
                if (none && pairing) Report(new Searching());
            }
            catch (OperationCanceledException) { }
            catch (Exception e) { Log.Write("오류", $"{e.GetType().Name} {e.Message}"); }
            if (ct.IsCancellationRequested) return;
            var wait = pairing ? 0.5 : Backoff[Math.Min(fails, Backoff.Length - 1)];
            fails++;
            try { await wake.WaitAsync(TimeSpan.FromSeconds(wait), ct); } catch (OperationCanceledException) { return; }
        }
    }

    /// <summary>찾는 순서: 마지막 주소 → 같은 네트워크에 묻기 → 저장해 둔 맥 이름.</summary>
    async IAsyncEnumerable<IPEndPoint> CandidatesAsync(bool pairing, [EnumeratorCancellation] CancellationToken ct)
    {
        if (o.Host is { } h) { yield return new IPEndPoint(IPAddress.Parse(h), o.TcpPort); yield break; }
        var p = pairing ? null : peers.Peer;
        if (IPAddress.TryParse(p?.LastHost, out var last)) yield return new IPEndPoint(last, o.TcpPort);
        if (await Discovery.FindAsync(id.DeviceId, p?.DeviceId, o.Skip, o.UdpPort, TimeSpan.FromSeconds(3), ct, Manual is { } m ? [m] : []) is { } found) yield return found;
        if (p is null || p.Name.Length == 0) yield break;
        IPAddress[] named = [];
        try { named = await Dns.GetHostAddressesAsync(p.Name + ".local", AddressFamily.InterNetwork, ct).WaitAsync(TimeSpan.FromSeconds(3), ct); }
        catch (Exception e) when (e is SocketException or TimeoutException or ArgumentException) { }
        foreach (var a in named) yield return new IPEndPoint(a, o.TcpPort);
    }

    /// <summary>한 주소로 걸어 본다. 한 번이라도 연결됐으면 끊긴 뒤 true.</summary>
    async Task<bool> TryAsync(IPEndPoint ep, bool pairing, CancellationToken ct)
    {
        using var cts = CancellationTokenSource.CreateLinkedTokenSource(ct);
        using var sock = new Socket(AddressFamily.InterNetwork, SocketType.Stream, ProtocolType.Tcp) { NoDelay = true };
        var c = new Conn { Pairing = pairing, Cts = cts, Host = ep.Address.ToString() };
        current = cts;
        try
        {
            using (var dial = CancellationTokenSource.CreateLinkedTokenSource(cts.Token))
            {
                dial.CancelAfter(1500);
                try { await sock.ConnectAsync(ep, dial.Token); }
                catch (Exception e) when (e is SocketException || (e is OperationCanceledException && !cts.IsCancellationRequested))
                { Report(new Disconnected("맥에 닿지 않음")); return false; }
            }
            c.Stream = new NetworkStream(sock);
            await HandshakeAsync(c);
            await TalkAsync(c);
        }
        catch (LinkException e) { c.Reason ??= e.Message; }
        catch (CryptographicException) { c.Reason ??= "암호가 맞지 않는 프레임"; }
        catch (WireException e) { c.Reason ??= "망가진 메시지: " + e.Message; }
        catch (IOException) { c.Reason ??= "맥이 연결을 닫음"; }
        catch (OperationCanceledException) { c.Reason ??= "연결을 멈춤"; }
        finally
        {
            outgoing = null; current = null;
            c.Cipher?.Dispose();
            if (c.Asked) PairEnded?.Invoke();
        }
        if (!ct.IsCancellationRequested) Report(c.Reason == ByeText(4) ? new Waiting() : new Disconnected(c.Reason!));
        return c.Ready;
    }

    sealed class Conn
    {
        public required bool Pairing; public required CancellationTokenSource Cts; public required string Host;
        public NetworkStream Stream = null!;
        public FrameCipher? Cipher;
        public bool Ready, Asked, LocalOk;
        public string? Reason, MacName;
        public byte[] MacId = [], MacStatic = [];
        public string Sas = "";
        public long LastRecv = Environment.TickCount64;
    }

    static async Task<byte[]> ReadFrameAsync(Conn c, CancellationToken ct)
    {
        var h = new byte[4];
        await c.Stream.ReadExactlyAsync(h, ct);
        var n = BinaryPrimitives.ReadUInt32LittleEndian(h);
        if (n == 0 || n > (c.Ready ? Wire.MaxFrame : 512)) throw new LinkException($"프레임 길이가 너무 큼({n})");
        var b = new byte[n];
        await c.Stream.ReadExactlyAsync(b, ct);
        c.LastRecv = Environment.TickCount64;
        return b;
    }

    static ValueTask WritePlainAsync(Conn c, byte[] body, CancellationToken ct)
    {
        var f = new byte[4 + body.Length];
        BinaryPrimitives.WriteUInt32LittleEndian(f, (uint)body.Length);
        body.CopyTo(f, 4);
        return c.Stream.WriteAsync(f, ct);
    }

    static string ByeText(byte r) => r switch
    {
        1 => "앱 버전이 다름",
        2 => "맥이 모르는 기기라고 함 - 새 기기 연결을 다시 해 주세요",
        3 => "맥 앱이 꺼짐",
        4 => "맥에서 '새 기기 연결'을 먼저 눌러 주세요",
        5 => "새 기기 확인을 취소함",
        _ => $"맥이 끊음({r})",
    };

    async Task HandshakeAsync(Conn c)
    {
        using var limit = CancellationTokenSource.CreateLinkedTokenSource(c.Cts.Token);
        limit.CancelAfter(5000);
        var ct = limit.Token;
        try
        {
            using var eph = ECDiffieHellman.Create(ECCurve.NamedCurves.nistP256);
            var ephW = Handshake.ToX963(eph.ExportParameters(false).Q);
            var nonceW = RandomNumberGenerator.GetBytes(32);
            byte[] hello = [.. "IEUM"u8, o.Version, c.Pairing ? (byte)1 : (byte)0, .. id.DeviceId,
                .. c.Pairing ? Handshake.Commit(id.PublicKey, ephW, nonceW) : [.. ephW, .. nonceW]];
            await WritePlainAsync(c, hello, ct);
            var r = await ReadFrameAsync(c, ct);
            if (r.Length == 2 && r[0] == 0x30) throw new LinkException(ByeText(r[1]));
            if (r.Length != (c.Pairing ? 178 : 113)) throw new LinkException("망가진 인사");
            c.MacId = r[..16];
            byte[] ephM = r[16..81], nonceM = r[81..113];
            byte[] transcript = [.. hello, .. r];
            if (c.Pairing)
            {
                c.MacStatic = r[113..];
                byte[] reveal = [.. id.PublicKey, .. ephW, .. nonceW];
                await WritePlainAsync(c, reveal, ct);
                transcript = [.. transcript, .. reveal];
                c.Sas = Handshake.Sas(id.PublicKey, ephW, nonceW, c.MacStatic, ephM, nonceM);
            }
            else
            {
                var p = peers.Peer!;
                if (!p.DeviceId.SequenceEqual(c.MacId)) throw new LinkException("저장된 맥이 아님");
                c.MacStatic = p.PublicKey;
            }
            var (w2m, m2w) = Handshake.DeriveKeys(Handshake.SharedX(eph, ephM), nonceW, nonceM);
            c.Cipher = new FrameCipher(w2m, m2w);
            await c.Stream.WriteAsync(c.Cipher.Seal(Wire.Encode(new Auth(id.Sign(Handshake.AuthDigest(Handshake.RoleWindows, transcript))))), ct);
            var m = Wire.Decode(c.Cipher.Open(await ReadFrameAsync(c, ct)));
            if (m is not Auth a || !Handshake.Verify(a.Signature, Handshake.AuthDigest(Handshake.RoleMac, transcript), c.MacStatic))
                throw new LinkException("맥의 서명이 맞지 않음");
        }
        catch (OperationCanceledException) when (!c.Cts.IsCancellationRequested) { throw new LinkException("인사가 5초 안에 끝나지 않음"); }
    }

    async Task TalkAsync(Conn c)
    {
        var ct = c.Cts.Token;
        var ch = Channel.CreateUnbounded<object>(new() { SingleReader = true });
        outgoing = ch;
        var writer = WriteLoopAsync(c, ch.Reader, ct);
        var watch = WatchAsync(c, ch.Writer, ct);
        try
        {
            if (c.Pairing) Ask(c, ch.Writer); else BecomeReady(c, peers.Peer!);
            while (true)
            {
                var m = Wire.Decode(c.Cipher!.Open(await ReadFrameAsync(c, ct)));
                switch (m)
                {
                    case Ping p: ch.Writer.TryWrite(new Pong(p.Seq)); break;
                    case Pong: break;
                    case Bye b: throw new LinkException(ByeText(b.Reason));
                    case PairOk ok when c.Pairing && !c.Ready:
                        lock (c) { c.MacName = ok.Name; }
                        FinishPairing(c);
                        break;
                    case Auth or PairOk: throw new LinkException("순서가 틀린 메시지");
                    default:
                        if (!c.Ready) throw new LinkException("순서가 틀린 메시지");
                        MsgReceived?.Invoke(m);
                        break;
                }
            }
        }
        finally
        {
            ch.Writer.TryComplete();
            await Task.WhenAny(writer, Task.Delay(300, CancellationToken.None));   // 마지막 인사(Bye)가 나갈 시간
            c.Cts.Cancel();
            await Task.WhenAll(writer, watch);
        }
    }

    void Ask(Conn c, ChannelWriter<object> w)
    {
        c.Asked = true;
        PairCode?.Invoke(c.Sas, yes =>
        {
            if (!yes) { w.TryWrite(new Bye(5)); c.Reason ??= ByeText(5); w.TryComplete(); return; }
            lock (c) { if (c.LocalOk) return; c.LocalOk = true; }
            w.TryWrite(new PairOk(o.Name));
            FinishPairing(c);
        });
    }

    void FinishPairing(Conn c)
    {
        lock (c)
        {
            if (c.Ready || !c.LocalOk || c.MacName is null) return;
            BecomeReady(c, new Peer(c.MacId, c.MacStatic, c.MacName, null));
        }
        Log.Write("새 기기", "저장함");
        c.Asked = false;
        PairEnded?.Invoke();
    }

    void BecomeReady(Conn c, Peer p)
    {
        if (p.LastHost != c.Host) p = p with { LastHost = c.Host };
        if (p != peers.Peer) peers.Save(p);
        c.Ready = true;
        fails = 0;
        Log.Write("연결됨", c.Host);
        Report(new Connected(p.Name));
    }

    static async Task WriteLoopAsync(Conn c, ChannelReader<object> r, CancellationToken ct)
    {
        try
        {
            await foreach (var item in r.ReadAllAsync(ct))
                await c.Stream.WriteAsync(item is Msg m ? c.Cipher!.Seal(Wire.Encode(m)) : ((Func<FrameCipher, byte[]>)item)(c.Cipher!), ct);
            if (c.Reason is not null) c.Cts.Cancel();
        }
        catch (Exception e) when (e is IOException or OperationCanceledException or ObjectDisposedException) { }
    }

    static async Task WatchAsync(Conn c, ChannelWriter<object> w, CancellationToken ct)
    {
        try
        {
            for (int i = 0; ; i++)
            {
                if (Environment.TickCount64 - c.LastRecv > 3000) { c.Reason ??= "3초 동안 응답 없음"; c.Cts.Cancel(); return; }
                if (i % 4 == 0) w.TryWrite(new Ping(0));
                await Task.Delay(250, ct);
            }
        }
        catch (OperationCanceledException) { }
    }
}
