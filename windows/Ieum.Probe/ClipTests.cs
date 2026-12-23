using Ieum.Core;

namespace Ieum.Probe;

static partial class SelfTest
{
    static void ClipTests()
    {
        var p = new ClipPolicy();
        Check(!p.ShouldSend(null, false) && !p.ShouldSend("", false), "clip empty");
        Check(p.ShouldSend(new string('a', 1_048_576), false), "clip max size");
        Check(!p.ShouldSend(new string('a', 1_048_577), false), "clip over max");
        Check(!p.ShouldSend(new string('가', 349_526), false), "clip bytes, not letters");
        Check(!p.ShouldSend("비밀", true) && p.ShouldSend("비밀", false), "clip concealed is not remembered");
        Check(p.ShouldSend("가", false) && !p.ShouldSend("가", false), "clip same twice");
        p.DidReceive("나");
        Check(!p.ShouldSend("나", false), "clip no echo");
        Check(p.ShouldSend("가", false), "clip old text again after receiving another");
        Check(ClipPolicy.FromWindows("a\r\nb\nc") == "a\nb\nc" && ClipPolicy.ToWindows("a\nb\r\nc") == "a\r\nb\r\nc", "clip newlines");
    }
}
