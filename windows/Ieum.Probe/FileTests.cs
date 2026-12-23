using Ieum.Core;

namespace Ieum.Probe;

static partial class SelfTest
{
    static void FileTests()
    {
        foreach (var (from, to) in new[] { ("기획안.pdf", "기획안.pdf"), ("a:b?.txt", "a_b_.txt"), ("..", "__"), (".", "_"), ("", "_"), ("a/b\\c", "a_b_c"), ("끝점. ", "끝점__"), ("CON", "_CON"), ("com1.txt", "_com1.txt"), ("comb.txt", "comb.txt"), (".env", ".env") })
            Check(FileName.Clean(from) == to, $"clean name {from}: {FileName.Clean(from)}");
        var used = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        Check((FileName.Free("a.txt", used), FileName.Free("A.txt", used), FileName.Free("a.txt", used)) is ("a.txt", "A (2).txt", "a (3).txt"), "same names get numbers");

        // 보내는 쪽과 받는 쪽을 바로 이어 본다
        var dir = TempDir();
        string from1 = Path.Combine(dir, "src"), root = Path.Combine(dir, "tmp");
        Directory.CreateDirectory(Path.Combine(from1, "폴더", "하위"));
        File.WriteAllText(Path.Combine(from1, "폴더", "하위", "글.txt"), "안녕"); File.WriteAllBytes(Path.Combine(from1, "폴더", "빈것"), []);
        var big = new byte[3_000_001]; new Random(1).NextBytes(big); File.WriteAllBytes(Path.Combine(from1, "big.bin"), big);
        Directory.CreateDirectory(Path.Combine(root, "옛것")); Directory.CreateDirectory(Path.Combine(root, "어제것"));
        Directory.SetLastWriteTimeUtc(Path.Combine(root, "옛것"), DateTime.UtcNow.AddDays(-8)); Directory.SetLastWriteTimeUtc(Path.Combine(root, "어제것"), DateTime.UtcNow.AddDays(-1));
        FileSender? s = null; FileReceiver? r = null;
        List<CopyState> seen = [];
        ulong ahead = 0, sent = 0;
        s = new FileSender(m => { if (m is FileData d) { sent += (ulong)d.Bytes.Length; } r!.Handle(m); });
        r = new FileReceiver(root, m => { if (m is FileAck a) ahead = Math.Max(ahead, sent - a.Bytes); s.Handle(m); });
        r.Changed += c => { lock (seen) seen.Add(c); };
        var j = r.Plan(s.Make([Path.Combine(from1, "폴더"), Path.Combine(from1, "big.bin")])!);
        Check(!File.Exists(j.Paths[1]) && !Directory.Exists(j.Paths[0]), "nothing exists before the drop");
        r.Start(j);
        Check(j.Ended.WaitOne(5000) && j.Ok, "files arrive");
        Check(File.ReadAllText(Path.Combine(j.Paths[0], "하위", "글.txt")) == "안녕" && new FileInfo(Path.Combine(j.Paths[0], "빈것")).Length == 0, "folder contents");
        Check(File.ReadAllBytes(j.Paths[1]).AsSpan().SequenceEqual(big), "big file is the same");
        Check(Math.Abs((File.GetLastWriteTimeUtc(j.Paths[1]) - File.GetLastWriteTimeUtc(Path.Combine(from1, "big.bin"))).TotalMilliseconds) < 2, "modified time kept");
        Check(ahead <= Wire.FileWindow, $"never too far ahead: {ahead}");
        Check(!Directory.Exists(Path.Combine(root, "옛것")), "week-old leftovers swept");
        Check(Directory.Exists(Path.Combine(root, "어제것")), "recent drops are kept (a program may still be using the file)");
        lock (seen) Check(seen[^1] == new CopyState(CopyPhase.Done, 3, 3_000_007, 3_000_007, CopyFailure.None), $"final state {seen[^1]}");
        r.Finished(j);
        Check(SpinWait.SpinUntil(() => !Directory.Exists(Path.GetDirectoryName(j.Paths[0])), 2000), "temp cleared after hand-over");

        // 사라진 파일
        var gone = Path.Combine(from1, "gone.txt"); File.WriteAllText(gone, "x");
        var j2 = r.Plan(s.Make([gone])!); File.Delete(gone);
        r.Start(j2);
        Check(j2.Ended.WaitOne(5000) && !j2.Ok, "missing file fails");
        lock (seen) Check(seen[^1].Phase == CopyPhase.Failed && seen[^1].Why == CopyFailure.Read, $"missing file reason {seen[^1]}");
        // 폴더 밖으로 나가려는 이름
        var bad = new FileReceiver(Path.Combine(dir, "bad"), _ => { });
        var j3 = bad.Plan(new DragOffer(5, [new("../../evil.txt", false), new("d", true)])); bad.Start(j3);
        bad.Handle(new FileItem(5, 0, false, 1, 0, "")); bad.Handle(new FileData(5, [1])); bad.Handle(new FileDone(5, 0, true));
        bad.Handle(new FileItem(5, 1, true, 0, 0, "")); bad.Handle(new FileItem(5, 1, false, 1, 0, "../../../evil2.txt"));
        j3.Ended.WaitOne(1000);
        Check(!Directory.EnumerateFiles(dir, "evil*", SearchOption.AllDirectories).Any() && !File.Exists(Path.Combine(Path.GetDirectoryName(dir)!, "evil.txt")), "names cannot leave the folder");
    }
}
