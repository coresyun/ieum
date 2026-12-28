using Ieum.Core;

namespace Ieum.Probe;

/// <summary>윈도우 대신 받은 입력을 글자로 남긴다.</summary>
sealed class TextSink(Action<string> write) : IInputSink
{
    public void MoveAbs(ushort x, ushort y) => write($"move {x} {y}");
    public void Button(byte b, bool down) => write($"button {b} {(down ? "down" : "up")}");
    public void Wheel(short dy, short dx) => write($"wheel {dy} {dx}");
    public void Key(ushort usage, bool down) => write($"key 0x{usage:x2} {(down ? "down" : "up")}");
    public void MaskKey() => write("mask");
}

static partial class SelfTest
{
    static void InputTests()
    {
        List<string> log = [];
        List<string> Run(params Msg[] ms)
        {
            log.Clear();
            var r = new InputRouter(new TextSink(log.Add));
            foreach (var m in ms) r.Handle(m);
            return log;
        }
        void Same(string name, List<string> got, params string[] want) => Check(got.SequenceEqual(want), $"{name}: {string.Join(", ", got)}");

        Same("enter moves", Run(new Enter(0, 100)), "move 0 100");
        Same("nothing before enter", Run(new MouseMove(1, 1), new Key(4, true), new Button(1, true), new Wheel(120, 0)));
        Same("leave releases once", Run(new Enter(0, 0), new Key(4, true), new Leave(), new Leave()), "move 0 0", "key 0x04 down", "key 0x04 up");
        Same("up without down ignored", Run(new Enter(0, 0), new Key(4, false), new Button(1, false)), "move 0 0");
        Same("repeat passes", Run(new Enter(0, 0), new Key(4, true), new Key(4, true), new Key(4, false)), "move 0 0", "key 0x04 down", "key 0x04 down", "key 0x04 up");
        Same("hangul does not repeat", Run(new Enter(0, 0), new Key(0x90, true), new Key(0x90, true), new Key(0x90, false)), "move 0 0", "key 0x90 down", "key 0x90 up");
        Same("hotkey leftovers masked", Run(new Enter(0, 0), new Key(0xE3, true), new Key(0xE2, true), new Leave()),
            "move 0 0", "key 0xe3 down", "key 0xe2 down", "mask", "key 0xe2 up", "key 0xe3 up");
        Same("used modifier not masked", Run(new Enter(0, 0), new Key(0xE3, true), new Key(4, true), new Key(4, false), new Leave()),
            "move 0 0", "key 0xe3 down", "key 0x04 down", "key 0x04 up", "key 0xe3 up");
        Same("ctrl needs no mask", Run(new Enter(0, 0), new Key(0xE0, true), new ReleaseAll()), "move 0 0", "key 0xe0 down", "key 0xe0 up");
        Same("release-all keeps control", Run(new Enter(0, 0), new Button(1, true), new ReleaseAll(), new MouseMove(5, 6)),
            "move 0 0", "button 1 down", "button 1 up", "move 5 6");
        // 맥으로 돌아가면 포인터를 숨기고, 넘어오면 다시 보인다. 끌던 중에 돌아가면 그대로 둔다
        {
            log.Clear();
            var r = new InputRouter(new TextSink(_ => { }), null, on => log.Add(on ? "hide" : "show"));
            foreach (Msg m in new Msg[] { new Enter(0, 0), new Leave(), new Leave(), new Enter(0, 0), new Button(1, true), new Leave() }) r.Handle(m);
            Same("pointer hides on leave", [.. log], "show", "hide", "show");
        }
        // 파일을 끌고 들어오기
        List<string> Carry(bool ready, params Msg[] ms)
        {
            log.Clear();
            var r = new InputRouter(new TextSink(log.Add), (o, x, y) => { log.Add($"carry {o.Id} {x} {y}"); return ready; });
            foreach (var m in ms) r.Handle(m);
            return log;
        }
        var files = new DragOffer(7, [new("a", false)]);
        Same("carry presses after the window is ready", Carry(true, files, new Enter(3, 4), new MouseMove(5, 6), new Button(1, false)),
            "move 3 4", "carry 7 3 4", "button 1 down", "move 5 6", "button 1 up");
        Same("carry refused presses nothing", Carry(false, files, new Enter(3, 4), new Button(1, false)), "move 3 4", "carry 7 3 4");
        Same("carry released on leave", Carry(true, files, new Enter(3, 4), new Leave()), "move 3 4", "carry 7 3 4", "button 1 down", "button 1 up");
        Same("offer is used once", Carry(true, files, new Enter(0, 0), new Leave(), new Enter(1, 1)), "move 0 0", "carry 7 0 0", "button 1 down", "button 1 up", "move 1 1");
        Same("offer while inside ignored", Carry(true, new Enter(0, 0), files, new Leave(), new Enter(1, 1)), "move 0 0", "move 1 1");
        Same("offer forgotten when cut off", Run(new Enter(0, 0)), "move 0 0");
        { log.Clear(); var r = new InputRouter(new TextSink(log.Add), (_, _, _) => true); r.Handle(files); r.ReleaseAll(); r.Handle(new Enter(1, 1)); Same("offer dropped on disconnect", log, "move 1 1"); }
        Same("bad button ignored", Run(new Enter(0, 0), new Button(9, true)), "move 0 0");

        // 무작위로 100번 드나들어도 눌린 채 남는 키가 없다(sink가 본 기준으로도)
        var rnd = new Random(7); var held = new HashSet<string>(); bool clean = true;
        var fuzz = new InputRouter(new TextSink(s =>
        {
            var p = s.Split(' ');
            if (p[0] is "key" or "button") { if (p[2] == "down") held.Add(p[0] + p[1]); else held.Remove(p[0] + p[1]); }
        }));
        ushort[] keys = [4, 5, 0x28, 0x90, 0xE0, 0xE1, 0xE2, 0xE3, 0xE6];
        for (int i = 0; i < 100; i++)
        {
            fuzz.Handle(new Enter(0, 0));
            for (int k = rnd.Next(1, 40); k > 0; k--)
                fuzz.Handle(rnd.Next(4) == 0 ? new Button((byte)rnd.Next(1, 6), rnd.Next(2) == 0) : new Key(keys[rnd.Next(keys.Length)], rnd.Next(2) == 0));
            if (rnd.Next(2) == 0) fuzz.Handle(new Leave()); else fuzz.ReleaseAll();
            clean &= !fuzz.AnyDown && held.Count == 0;
        }
        Check(clean, "nothing stays pressed after 100 cycles");

        (ushort, ushort, bool, ushort)[] map =
        [
            (0x04, 0x1E, false, 0), (0x1D, 0x2C, false, 0), (0x1E, 0x02, false, 0), (0x27, 0x0B, false, 0), (0x28, 0x1C, false, 0),
            (0x2C, 0x39, false, 0), (0x3A, 0x3B, false, 0), (0x45, 0x58, false, 0), (0x4F, 0x4D, true, 0), (0x4C, 0x53, true, 0),
            (0x58, 0x1C, true, 0), (0x62, 0x52, false, 0), (0xE0, 0x1D, false, 0), (0xE4, 0x1D, true, 0), (0xE2, 0x38, false, 0),
            (0xE3, 0x5B, true, 0), (0xE1, 0x2A, false, 0), (0xE5, 0x36, false, 0), (0x90, 0, false, 0x15),
        ];
        foreach (var (usage, scan, ext, vk) in map)
            Check(KeyMapWin.TryMap(usage, out var s, out var e, out var v) && (s, e, v) == (scan, ext, vk), $"scan code 0x{usage:x2}");
        Check(!KeyMapWin.TryMap(0xFFFF, out _, out _, out _) && !KeyMapWin.TryMap(0, out _, out _, out _), "unknown key");
    }
}
