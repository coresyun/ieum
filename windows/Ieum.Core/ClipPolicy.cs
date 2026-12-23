using System.Text;

namespace Ieum.Core;

/// <summary>복사한 글자를 보낼지 정한다. 내용은 기록에 남기지 않는다.</summary>
public sealed class ClipPolicy
{
    string? shared;     // 지금 양쪽 컴퓨터가 같이 가진 글자

    public bool ShouldSend(string? text, bool concealed)
    {
        if (string.IsNullOrEmpty(text) || concealed || text == shared || Encoding.UTF8.GetByteCount(text) > Wire.MaxClip) return false;
        shared = text;
        return true;
    }

    public void DidReceive(string text) => shared = text;

    public static string FromWindows(string s) => s.Replace("\r\n", "\n");
    public static string ToWindows(string s) => FromWindows(s).Replace("\n", "\r\n");
}
