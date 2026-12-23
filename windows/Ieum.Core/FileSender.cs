using System.Collections.Concurrent;

namespace Ieum.Core;

/// <summary>끌고 넘어간 파일을 상대가 놓은 뒤 달라는 순서대로 보낸다. 파일 이름은 기록에 남기지 않는다.</summary>
public sealed class FileSender
{
    sealed class Offer(string[] paths)
    {
        public readonly string[] Paths = paths;
        public readonly HashSet<ushort> Asked = [];
        public int Left = paths.Length;
        public ulong Sent, Acked;
        public bool Dead;
        public List<Entry>?[]? Lists;
    }
    readonly record struct Entry(string File, string Path, bool Dir, ulong Size, long Time);

    readonly Action<Msg> send;
    readonly object gate = new();
    readonly Dictionary<uint, Offer> offers = [];
    readonly BlockingCollection<(uint, Offer, ushort)> work = [];

    public FileSender(Action<Msg> send)
    {
        this.send = send;
        new Thread(() => { foreach (var (id, o, i) in work.GetConsumingEnumerable()) Run(id, o, i); }) { IsBackground = true, Name = "ieum.files.send" }.Start();
    }

    /// <summary>끌고 넘어갈 파일을 정한다. 한 번에 알릴 수 없을 만큼 많으면 null.</summary>
    public DragOffer? Make(string[] paths)
    {
        var items = paths.Select(p => new DragItem(NameOf(p), Directory.Exists(p))).ToArray();
        if (items.Length is 0 or > ushort.MaxValue || items.Sum(i => System.Text.Encoding.UTF8.GetByteCount(i.Name) + 3) >= Wire.MaxClip) return null;
        var id = (uint)Random.Shared.NextInt64(1, uint.MaxValue);
        lock (gate)
        {
            foreach (var old in offers.Where(o => o.Value.Asked.Count == 0).Select(o => o.Key).ToArray()) offers.Remove(old);     // 놓지 않은 옛 끌기는 버린다
            offers[id] = new Offer(paths);
        }
        return new(id, items);
    }

    /// <summary>드라이브째 끌면 이름이 없으므로 글자만 쓴다(C:\ → C).</summary>
    static string NameOf(string path) => Path.GetFileName(Path.TrimEndingDirectorySeparator(path)) is { Length: > 0 } n ? n : path[..1];

    public void Handle(Msg m)
    {
        switch (m)
        {
            case FileGet g:
                Offer? o;
                lock (gate) if (!offers.TryGetValue(g.Id, out o) || g.Item >= o.Paths.Length || !o.Asked.Add(g.Item)) o = null;
                if (o is null) send(new FileDone(g.Id, g.Item, false)); else work.Add((g.Id, o, g.Item));
                break;
            case FileAck a: lock (gate) { if (offers.TryGetValue(a.Id, out var x)) { x.Acked = Math.Max(x.Acked, Math.Min(a.Bytes, x.Sent)); System.Threading.Monitor.PulseAll(gate); } } break;
            case DragCancel c: lock (gate) { if (offers.Remove(c.Id, out var y)) { y.Dead = true; System.Threading.Monitor.PulseAll(gate); } } break;
        }
    }

    /// <summary>연결이 끊김.</summary>
    public void Stop() { lock (gate) { foreach (var o in offers.Values) o.Dead = true; offers.Clear(); System.Threading.Monitor.PulseAll(gate); } }

    bool Dead(Offer o) { lock (gate) return o.Dead; }

    void Run(uint id, Offer o, ushort i)
    {
        if (Dead(o)) return;
        if (o.Lists is null)
        {
            o.Lists = [.. o.Paths.Select(ListAll)];
            var files = o.Lists.Where(l => l is not null).SelectMany(l => l!).Where(e => !e.Dir).ToArray();
            send(new FileTotal(id, (uint)files.Length, files.Aggregate(0ul, (n, e) => n + e.Size)));
        }
        var ok = o.Lists[i] is not null;
        foreach (var e in o.Lists[i] ?? [])
        {
            if (Dead(o)) return;
            send(new FileItem(id, i, e.Dir, e.Size, e.Time, e.Path));
            if (!e.Dir && !(ok = Copy(id, o, e))) break;
        }
        if (Dead(o)) return;
        if (!ok) Log.Write("파일", "읽지 못한 파일이 있어 멈춤");
        send(new FileDone(id, i, ok));
        lock (gate) if (--o.Left == 0) offers.Remove(id);
    }

    /// <summary>처음에 알린 크기만큼 정확히 보낸다. 모자라면 false.</summary>
    bool Copy(uint id, Offer o, Entry e)
    {
        try
        {
            using var f = new FileStream(e.File, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete, 1);
            for (var left = e.Size; left > 0;)
            {
                var b = new byte[Math.Min(left, Wire.FileChunk)];
                var n = f.ReadAtLeast(b, b.Length, throwOnEndOfStream: false);
                if (n < b.Length) return false;
                left -= (ulong)n;
                lock (gate)
                {
                    while (!o.Dead && o.Sent + (ulong)n > o.Acked + Wire.FileWindow) System.Threading.Monitor.Wait(gate);
                    if (o.Dead) return false;
                    o.Sent += (ulong)n;
                }
                send(new FileData(id, b));
            }
            return true;
        }
        catch (Exception x) when (x is IOException or UnauthorizedAccessException) { return false; }
    }

    /// <summary>항목 하나에 든 것 전부. 링크는 엉뚱한 곳까지 따라가지 않게 뺀다. 읽을 수 없으면 null.</summary>
    static List<Entry>? ListAll(string root)
    {
        static long Time(FileSystemInfo f) => new DateTimeOffset(f.LastWriteTimeUtc).ToUnixTimeMilliseconds();
        try
        {
            if (File.Exists(root)) { var f = new FileInfo(root); return [new(f.FullName, "", false, (ulong)f.Length, Time(f))]; }
            var top = new DirectoryInfo(root);
            if (!top.Exists) return null;
            List<Entry> all = [new(top.FullName, "", true, 0, Time(top))];
            void Walk(DirectoryInfo d, string at)
            {
                foreach (var x in d.EnumerateFileSystemInfos())
                {
                    if (x.LinkTarget is not null) continue;
                    var path = at + x.Name;
                    if (x is DirectoryInfo sub) { all.Add(new(sub.FullName, path, true, 0, Time(sub))); Walk(sub, path + "/"); }
                    else all.Add(new(x.FullName, path, false, (ulong)((FileInfo)x).Length, Time(x)));
                }
            }
            Walk(top, "");
            return all;
        }
        catch (Exception x) when (x is IOException or UnauthorizedAccessException) { return null; }
    }
}
