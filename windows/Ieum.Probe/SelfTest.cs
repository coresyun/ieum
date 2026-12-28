using System.Text;
using Ieum.Core;

namespace Ieum.Probe;

static partial class SelfTest
{
    static int passed, failed;

    static void Check(bool cond, string name)
    {
        if (cond) passed++; else { failed++; Console.WriteLine("FAIL " + name); }
    }

    static void Throws<T>(string name, Action body) where T : Exception
    {
        try { body(); Check(false, name); } catch (T) { Check(true, name); }
    }

    static string TempDir() => Directory.CreateTempSubdirectory("ieum-cs-").FullName;

    public static int Run(string[] args)
    {
        LogTests();
        WireTests();
        InputTests();
        SmoothTests();
        ClipTests();
        FileTests();
        UiTests();
        CryptoTests(args.Contains("--write-vectors"));
        if (failed > 0) { Console.WriteLine($"FAILED {failed}, passed {passed}"); return 1; }
        Console.WriteLine($"ALL PASS ({passed})");
        return 0;
    }

    static void LogTests()
    {
        var dir = TempDir();
        var file = Path.Combine(dir, "log.txt");
        Log.Start(dir);
        Log.Write("a", "b");
        Check(File.ReadAllText(file).Contains("\ta\tb\n"), "log line format");
        Log.Write("줄", "바꿈\n둘째");
        Check(File.ReadAllLines(file).Length == 2, "log detail stays on one line");
        var big = new string('x', 100_000);
        for (int i = 0; i < 35; i++) Log.Write("big", big);
        var names = Directory.GetFiles(dir).Select(Path.GetFileName).Order().ToArray();
        Check(names.SequenceEqual(new[] { "log.old.txt", "log.txt" }), "only two log files");
        Check(new FileInfo(file).Length < 1_048_576, "log.txt under 1MB");
    }
}
