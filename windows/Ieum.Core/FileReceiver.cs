using System.Collections.Concurrent;

namespace Ieum.Core;

public enum CopyPhase { Idle, Busy, Done, Failed, Cancelled }
public enum CopyFailure { None, Lost, Space, Read, Write }
/// <summary>받는 일의 지금 모습. 알림이 이것만 보고 그린다.</summary>
public readonly record struct CopyState(CopyPhase Phase, int Files, ulong Total, ulong Done, CopyFailure Why);

/// <summary>맥이 끌고 온 파일을 임시 폴더에 받는다. 다 받으면 놓은 프로그램이 거기서 가져간다. 중간에 멈추면 받던 것을 지운다.</summary>
public sealed class FileReceiver
{
    /// <summary>한 번의 끌기. Paths는 끌기 시작할 때 이미 정해지고, 파일은 Start 뒤에 생긴다.</summary>
    public sealed class Job
    {
        internal uint Id;
        internal string Dir = "";
        /// <summary>다 받은 뒤 파일이 놓일 자리.</summary>
        public required string[] Paths { get; init; }
        /// <summary>끝났을 때(성공·실패) 켜진다.</summary>
        public ManualResetEvent Ended { get; } = new(false);
        public bool Ok { get; internal set; }
        internal bool Started;
        internal int Finished, Files;
        internal ulong Total, Got, Acked, Left;
        internal long Time;
        internal FileStream? File;
        internal string At = "";
    }

    readonly Action<Msg> send;
    readonly string root;
    readonly BlockingCollection<Action> work = [];
    Job? job;                                   // 지금 받는 것

    /// <summary>백그라운드에서 부른다.</summary>
    public event Action<CopyState>? Changed;

    public FileReceiver(string root, Action<Msg> send)
    {
        this.root = root; this.send = send;
        new Thread(() =>
        {
            foreach (var a in work.GetConsumingEnumerable())
                try { a(); } catch (Exception e) { Log.Write("오류", $"파일 받기 {e.GetType().Name}"); }
        }) { IsBackground = true, Name = "ieum.files.receive" }.Start();
        work.Add(Sweep);
    }

    /// <summary>끌고 온 파일이 놓일 자리만 정해 둔다. 폴더도 파일도 아직 만들지 않는다.</summary>
    public Job Plan(DragOffer o)
    {
        var dir = Path.Combine(root, Guid.NewGuid().ToString("N")[..8]);
        var used = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        return new() { Id = o.Id, Dir = dir, Paths = [.. o.Items.Select(i => Path.Combine(dir, FileName.Free(FileName.Clean(i.Name), used)))] };
    }

    /// <summary>놓았으니 보내 달라고 한다. 앞의 것을 아직 받고 있으면 실패로 끝난다.</summary>
    public void Start(Job j) => work.Add(() =>
    {
        if (j.Started) return;
        j.Started = true;
        if (job is not null) { send(new DragCancel(j.Id)); j.Ended.Set(); return; }
        Sweep();
        job = j;
        try { Directory.CreateDirectory(j.Dir); } catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Fail(CopyFailure.Write); return; }
        for (int i = 0; i < j.Paths.Length; i++) send(new FileGet(j.Id, (ushort)i));
        Report();
    });

    public bool Busy => job is not null;

    /// <summary>놓지 않고 끝난 끌기.</summary>
    public void Drop(Job j) { send(new DragCancel(j.Id)); }

    /// <summary>놓은 프로그램이 다 가져감.</summary>
    public void Finished(Job j) => work.Add(() => Delete(j.Dir));

    public void Handle(Msg m) => work.Add(() => On(m));
    /// <summary>사용자가 취소함.</summary>
    public void Cancel() => work.Add(() => { if (job is { } j) { send(new DragCancel(j.Id)); End(CopyPhase.Cancelled, CopyFailure.None); } });
    /// <summary>연결이 끊김.</summary>
    public void Lost() => work.Add(() => End(CopyPhase.Failed, CopyFailure.Lost));

    void On(Msg m)
    {
        if (job is not { } j) return;
        switch (m)
        {
            case FileTotal t when t.Id == j.Id:
                j.Files = (int)Math.Min(t.Files, int.MaxValue); j.Total = t.Bytes;
                try { if ((ulong)new DriveInfo(Path.GetPathRoot(Path.GetFullPath(j.Dir))!).AvailableFreeSpace < t.Bytes) { Fail(CopyFailure.Space); return; } }
                catch (Exception e) when (e is IOException or UnauthorizedAccessException or ArgumentException) { }
                Report();
                break;
            case FileItem f when f.Id == j.Id:
                if (!Close(j)) { Fail(CopyFailure.Read); return; }
                try { Open(j, f); } catch (Exception e) when (e is IOException or UnauthorizedAccessException or InvalidDataException or ArgumentException or NotSupportedException) { Fail(CopyFailure.Write); }
                break;
            case FileData d when d.Id == j.Id:
                if (j.File is null || (ulong)d.Bytes.Length > j.Left) { Fail(CopyFailure.Read); return; }
                try { j.File.Write(d.Bytes); }
                catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Fail((e.HResult & 0xFFFF) is 0x70 or 0x27 ? CopyFailure.Space : CopyFailure.Write); return; }
                j.Left -= (ulong)d.Bytes.Length; j.Got += (ulong)d.Bytes.Length;
                if (j.Got - j.Acked >= Wire.FileWindow / 4) { Ack(j); Report(); }
                break;
            case FileDone d when d.Id == j.Id:
                if (!Close(j) || !d.Ok) { Fail(CopyFailure.Read); return; }
                Ack(j);
                if (++j.Finished < j.Paths.Length) { Report(); return; }
                Log.Write("파일", $"{j.Files}개 받음");
                job = null; j.Ok = true;
                Changed?.Invoke(new(CopyPhase.Done, j.Files, j.Total, j.Got, CopyFailure.None));
                j.Ended.Set();
                break;
            case DragCancel c when c.Id == j.Id: End(CopyPhase.Failed, CopyFailure.Lost); break;
        }
    }

    void Ack(Job j) { j.Acked = j.Got; send(new FileAck(j.Id, j.Got)); }
    void Report() { if (job is { } j) Changed?.Invoke(new(CopyPhase.Busy, j.Files, j.Total, j.Got, CopyFailure.None)); }

    static void Open(Job j, FileItem f)
    {
        if (f.Item >= j.Paths.Length) throw new InvalidDataException();
        var at = j.Paths[f.Item];
        if (f.Path.Length > 0) at = f.Path.Split('/').Aggregate(at, (a, p) => Path.Combine(a, FileName.Clean(p)));
        if (f.Dir) { if (Directory.Exists(at) || File.Exists(at)) throw new IOException(); Directory.CreateDirectory(at); return; }
        j.File = new FileStream(at, FileMode.CreateNew, FileAccess.Write, FileShare.Read, 1);
        (j.At, j.Left, j.Time) = (at, f.Size, f.Time);
    }

    /// <summary>받던 파일을 닫는다. 덜 왔으면 false.</summary>
    static bool Close(Job j)
    {
        if (j.File is not { } f) return true;
        f.Dispose(); j.File = null;
        try { if (j.Time > 0) File.SetLastWriteTimeUtc(j.At, DateTimeOffset.FromUnixTimeMilliseconds(j.Time).UtcDateTime); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or ArgumentException) { }
        return j.Left == 0;
    }

    void Fail(CopyFailure why) { if (job is { } j) send(new DragCancel(j.Id)); End(CopyPhase.Failed, why); }

    void End(CopyPhase phase, CopyFailure why)
    {
        if (job is not { } j) return;
        job = null; Close(j); Delete(j.Dir);
        if (phase == CopyPhase.Failed) Log.Write("파일", $"받다가 멈춤({why})");
        Changed?.Invoke(new(phase, j.Files, j.Total, j.Got, why));
        j.Ended.Set();
    }

    static void Delete(string dir) { try { if (Directory.Exists(dir)) Directory.Delete(dir, true); } catch (Exception e) when (e is IOException or UnauthorizedAccessException) { } }

    /// <summary>임시 폴더에 남은 옛것을 치운다. 놓은 프로그램이 그 자리에서 열어 쓸 수 있어(메모장 등) 일주일은 둔다. 탐색기는 다 가져가면 알려 주므로 그때 바로 지운다.</summary>
    void Sweep()
    {
        var older = TimeSpan.FromDays(7);
        try { foreach (var d in Directory.Exists(root) ? Directory.GetDirectories(root) : []) if (DateTime.UtcNow - Directory.GetLastWriteTimeUtc(d) >= older) Delete(d); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
    }
}

public static class FileName
{
    static readonly HashSet<string> Reserved = new(StringComparer.OrdinalIgnoreCase) { "CON", "PRN", "AUX", "NUL" };
    /// <summary>윈도우에서 쓸 수 없는 글자를 _로 바꾼다. 폴더를 벗어나는 이름도 여기서 막힌다.</summary>
    public static string Clean(string s)
    {
        var a = s.Select(c => c < 32 || "<>:\"/\\|?*".Contains(c) ? '_' : c).ToArray();
        for (int i = a.Length - 1; i >= 0 && a[i] is '.' or ' '; i--) a[i] = '_';
        var r = new string(a);
        if (r.Length == 0) return "_";
        var stem = r.Split('.')[0].TrimEnd();
        return Reserved.Contains(stem) || (stem.Length == 4 && stem[3] is >= '1' and <= '9' && stem[..3].ToUpperInvariant() is "COM" or "LPT") ? "_" + r : r;
    }

    /// <summary>같은 이름이 있으면 번호를 붙인다.</summary>
    public static string Free(string name, HashSet<string> used)
    {
        var n = name;
        for (int i = 2; !used.Add(n); i++) n = $"{Path.GetFileNameWithoutExtension(name)} ({i}){Path.GetExtension(name)}";
        return n;
    }
}
