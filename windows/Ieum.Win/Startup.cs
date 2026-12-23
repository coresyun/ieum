using Microsoft.Win32;

[assembly: System.Runtime.Versioning.SupportedOSPlatform("windows")]

namespace Ieum.Win;

/// <summary>윈도우를 켤 때 같이 켜기. 지금 사용자에게만 적용되는 시작 프로그램 목록을 쓴다.</summary>
static class Startup
{
    const string Run = @"Software\Microsoft\Windows\CurrentVersion\Run", Name = "Ieum";
    public const string Flag = "--startup";
    static string Command => $"\"{Environment.ProcessPath}\" {Flag}";

    /// <summary>압축을 풀지 않고 바로 실행하면 임시 폴더라 나중에 사라진다.</summary>
    public static bool Possible => !Environment.ProcessPath!.StartsWith(Path.GetTempPath(), StringComparison.OrdinalIgnoreCase)
        && !Environment.ProcessPath.Contains(@"\AppData\Local\Temp\", StringComparison.OrdinalIgnoreCase);

    public static bool On { get { using var k = Registry.CurrentUser.OpenSubKey(Run); return k?.GetValue(Name) is string; } }

    public static void Set(bool on)
    {
        if (on && !Possible) return;
        using var k = Registry.CurrentUser.CreateSubKey(Run);
        if (on) k.SetValue(Name, Command); else k.DeleteValue(Name, false);
        Core.Log.Write("자동 실행", on ? "켬" : "끔");
    }

    /// <summary>새 버전을 다른 폴더에서 실행했으면 그 위치로 고친다.</summary>
    public static void Refresh() { if (On && Possible) { using var k = Registry.CurrentUser.CreateSubKey(Run); k.SetValue(Name, Command); } }

    /// <summary>작업 표시줄이 어두운 색인지.</summary>
    public static bool DarkTaskbar
    {
        get { using var k = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize"); return k?.GetValue("SystemUsesLightTheme") is not 1; }
    }
}
