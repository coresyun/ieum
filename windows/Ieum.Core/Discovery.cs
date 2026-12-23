using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;

namespace Ieum.Core;

/// <summary>같은 네트워크에서 맥을 찾는다. 네트워크 연결마다 그 대역 주소로 0.5초 간격으로 묻는다.</summary>
public static class Discovery
{
    public static async Task<IPEndPoint?> FindAsync(byte[] myId, byte[]? expectId, byte[]? skipId, int udpPort, TimeSpan time,
        CancellationToken ct, params IPAddress[] extraTargets)
    {
        using var limit = CancellationTokenSource.CreateLinkedTokenSource(ct);
        limit.CancelAfter(time);
        var sockets = new List<(Socket Socket, IPEndPoint Target)>();
        try
        {
            foreach (var (local, target) in Networks().Concat(extraTargets.Select(t => (IPAddress.Any, t))))
            {
                var s = new Socket(AddressFamily.InterNetwork, SocketType.Dgram, ProtocolType.Udp) { EnableBroadcast = true };
                try { s.Bind(new IPEndPoint(local, 0)); sockets.Add((s, new IPEndPoint(target, udpPort))); }
                catch (SocketException) { s.Dispose(); }
            }
            if (sockets.Count == 0) return null;
            byte[] query = [.. "IEUMQ"u8, Wire.Version, .. myId];
            var found = new TaskCompletionSource<IPEndPoint?>(TaskCreationOptions.RunContinuationsAsynchronously);
            using var onLimit = limit.Token.Register(() => found.TrySetResult(null));
            foreach (var (s, _) in sockets) _ = ListenAsync(s, expectId, skipId, found, limit.Token);
            while (!found.Task.IsCompleted)
            {
                foreach (var (s, target) in sockets)
                    try { await s.SendToAsync(query, target, limit.Token); }
                    catch (Exception e) when (e is SocketException or OperationCanceledException) { }
                await Task.WhenAny(found.Task, Task.Delay(500, CancellationToken.None));
            }
            return await found.Task;
        }
        finally { limit.Cancel(); foreach (var (s, _) in sockets) s.Dispose(); }
    }

    static async Task ListenAsync(Socket s, byte[]? expectId, byte[]? skipId, TaskCompletionSource<IPEndPoint?> found, CancellationToken ct)
    {
        var buf = new byte[64];
        while (!ct.IsCancellationRequested)
        {
            try
            {
                var r = await s.ReceiveFromAsync(buf, new IPEndPoint(IPAddress.Any, 0), ct);
                var d = buf.AsMemory(0, r.ReceivedBytes);
                if (d.Length != 24 || !d.Span[..5].SequenceEqual("IEUMR"u8)) continue;
                if (expectId is not null && !d.Span[6..22].SequenceEqual(expectId)) continue;
                if (skipId is not null && d.Span[6..22].SequenceEqual(skipId)) continue;
                found.TrySetResult(new IPEndPoint(((IPEndPoint)r.RemoteEndPoint).Address, d.Span[22] | d.Span[23] << 8));
                return;
            }
            catch (SocketException) { await Task.Delay(50, CancellationToken.None); }   // 윈도우는 "닿지 않음" 답을 오류로 돌려준다
            catch (Exception e) when (e is OperationCanceledException or ObjectDisposedException) { return; }
        }
    }

    static IEnumerable<(IPAddress Local, IPAddress Broadcast)> Networks()
    {
        foreach (var n in NetworkInterface.GetAllNetworkInterfaces())
        {
            if (n.OperationalStatus != OperationalStatus.Up || n.NetworkInterfaceType == NetworkInterfaceType.Loopback) continue;
            foreach (var a in n.GetIPProperties().UnicastAddresses)
            {
                if (a.Address.AddressFamily != AddressFamily.InterNetwork) continue;
                byte[] ip = a.Address.GetAddressBytes(), mask = a.IPv4Mask.GetAddressBytes();
                yield return (a.Address, new IPAddress(ip.Select((b, i) => (byte)(b | ~mask[i])).ToArray()));
            }
        }
    }
}
