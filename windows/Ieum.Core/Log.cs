using System.Text;

namespace Ieum.Core;

/// <summary>기록 파일. 누른 키·마우스 위치·복사한 내용은 절대 넘기지 않는다.</summary>
public static class Log
{
    const int Limit = 1_048_576;
    static readonly Lock Gate = new();
    static string? dir;

    public static void Start(string folder)
    {
        lock (Gate) { Directory.CreateDirectory(folder); dir = folder; }
    }

    public static void Write(string ev, string detail = "")
    {
        lock (Gate)
        {
            if (dir is null) return;
            var clean = detail.Replace('\r', ' ').Replace('\n', ' ');
            var line = Encoding.UTF8.GetBytes($"{DateTimeOffset.Now:yyyy-MM-dd'T'HH:mm:ss.fffzzz}\t{ev}\t{clean}\n");
            var file = Path.Combine(dir, "log.txt");
            try
            {
                var info = new FileInfo(file);
                if (info.Exists && info.Length > 0 && info.Length + line.Length >= Limit)
                    File.Move(file, Path.Combine(dir, "log.old.txt"), overwrite: true);
                using var f = new FileStream(file, FileMode.Append, FileAccess.Write, FileShare.ReadWrite);
                f.Write(line);
            }
            catch (IOException) { }                     // 기록을 못 남겨도 앱은 계속 돈다
            catch (UnauthorizedAccessException) { }
        }
    }
}
