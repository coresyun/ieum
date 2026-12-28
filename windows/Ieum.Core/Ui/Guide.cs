namespace Ieum.Core.Ui;

public enum Page { None, Pair, Code, Cross, Where, Toast, NotFound, Status, Address }
/// <summary>창 안에서 누를 수 있는 것.</summary>
/// <remarks>More는 더 보기 메뉴를 여닫고 Shut은 열린 메뉴의 바깥을 누른 것. 둘 다 화면 안에서만 쓰고 앱에는 전하지 않는다.</remarks>
public enum Act { None, Close, Next, Done, Yes, No, Retry, Logs, Replace, Quit, Auto, More, Shut, Address, Connect }
/// <summary>창이 앱에 부탁하는 일.</summary>
public enum Ask { Yes, No, Retry, Logs, StartReplace, StopReplace, Quit, AutoOn, AutoOff, Seen, Host }

/// <summary>언제 어떤 안내를 보여 줄지 정한다. 그리기·네트워크와 떨어져 있어 따로 시험할 수 있다. 시각은 초.</summary>
public sealed class Guide(bool needsPairing, bool seen, bool quiet, bool auto, bool canAuto, Action<Ask> ask)
{
    /// <summary>맥은 "새 기기 연결…"을 누르기 전에는 대답하지 않으므로, 처음 연결할 때는 맥에 다녀올 만큼 기다린다.</summary>
    public const double SearchTime = 10, PairTime = 60, ToastTime = 4;

    public Page Page { get; private set; }
    public bool Connected { get; private set; }
    /// <summary>맥을 찾았고, 맥에서 누르기를 기다림.</summary>
    public bool Found { get; private set; }
    public bool Replacing { get; private set; }
    /// <summary>윈도우에서는 "같아요"를 눌렀고 맥의 답을 기다림.</summary>
    public bool Confirmed { get; private set; }
    public string Code { get; private set; } = "";
    public bool Auto { get; private set; } = auto;
    public bool CanAuto => canAuto;
    public bool Hover;
    /// <summary>직접 넣는 맥 주소(숫자와 점).</summary>
    public string Address { get; set; } = "";
    public bool AddressOk => Address.Count(c => c == '.') == 3 && System.Net.IPAddress.TryParse(Address, out var a) && a.AddressFamily == System.Net.Sockets.AddressFamily.InterNetwork;

    /// <summary>주소 칸에 한 글자. '\b'는 지우기.</summary>
    public void Type(char c, double t)
    {
        now = t;
        if (Page != Page.Address) return;
        if (c == '\b') { if (Address.Length > 0) Address = Address[..^1]; }
        else if ((char.IsAsciiDigit(c) || c == '.') && Address.Length < 15) Address += c;
    }
    /// <summary>다음에 Tick을 불러야 하는 시각.</summary>
    public double? Due { get; private set; }

    public bool NeedsPairing => needsPairing;
    bool needsPairing = needsPairing, seen = seen;
    double now;

    void Go(Page p, double? wait = null) { Page = p; Due = now + wait; }

    public void Start(double t)
    {
        now = t;
        if (quiet) return;                                   // 윈도우와 함께 켜질 때는 조용히
        if (needsPairing) Go(Page.Pair, PairTime); else Go(Page.Toast, SearchTime);
    }

    /// <summary>원래 연결의 상태.</summary>
    public void Link(LinkState s, double t)
    {
        now = t;
        var was = Connected;
        Connected = s is Connected;
        if (needsPairing) See(s is Waiting);
        if (!Connected || was) return;
        needsPairing = false;
        if (Replacing) return;                               // 새 맥을 찾는 동안에는 그 화면을 그대로 둔다
        if (Page is Page.Pair or Page.Code || (Page is Page.Toast or Page.NotFound && !seen)) Go(Page.Cross);
        else if (Page is Page.Toast or Page.NotFound) Go(Page.Toast, ToastTime);
    }

    /// <summary>바꿀 새 맥을 찾는 쪽의 상태.</summary>
    public void ReplaceLink(LinkState s, double t)
    {
        now = t;
        if (!Replacing) return;
        if (s is not Core.Connected) { See(s is Waiting); return; }
        Replacing = false;
        Go(Page.Cross);
    }

    void See(bool found)
    {
        if (Found == found) return;
        Found = found;
        if (found && Page == Page.NotFound) Go(Page.Pair);
        else if (Page == Page.Pair) Due = found ? null : now + PairTime;
    }

    public void ShowCode(string code, double t) { now = t; Code = code; Confirmed = false; Go(Page.Code); }

    public void CodeEnded(double t)
    {
        now = t;
        if (Page != Page.Code) return;
        Found = false;
        Go(Page.Pair, PairTime);
    }

    public void Tick(double t)
    {
        now = t;
        if (Due is not { } due || t < due) return;
        if (Page == Page.Toast && Connected) { if (Hover) Due = t + 1; else Hide(); }
        else if (Page is Page.Toast or Page.Pair) Go(Page.NotFound);
        else Due = null;
    }

    void Hide()
    {
        if (Replacing) { Replacing = false; ask(Ask.StopReplace); }
        Go(Page.None);
    }

    /// <summary>창 밖을 누름.</summary>
    public void Away(double t) { now = t; if (Page == Page.Status) Hide(); }

    public void IconClicked(double t)
    {
        now = t;
        if (Page is Page.Code or Page.Cross or Page.Where) return;
        if (Page is Page.Status or Page.Pair or Page.NotFound or Page.Address) Hide();
        else if (needsPairing) Go(Page.Pair, Found ? null : PairTime);
        else Go(Page.Status);
    }

    /// <summary>아이콘을 오른쪽 단추로 누름: 짝이 없어도 늘 상태판(이음 끄기가 있는 곳)을 연다.</summary>
    public void MenuClicked(double t)
    {
        now = t;
        if (Page is Page.Code or Page.Cross or Page.Where) return;
        var open = Page != Page.Status;
        Hide();
        if (open) Go(Page.Status);
    }

    public void Click(Act a, double t)
    {
        now = t;
        switch (a)
        {
            case Act.Close: Hide(); break;
            case Act.Next: Go(Page.Where); if (!seen) Auto = canAuto; break;
            case Act.Done: seen = true; Hide(); if (canAuto) ask(Auto ? Ask.AutoOn : Ask.AutoOff); ask(Ask.Seen); break;
            case Act.Yes: Confirmed = true; ask(Ask.Yes); break;
            case Act.No: ask(Ask.No); break;
            case Act.Retry: ask(Ask.Retry); if (needsPairing || Replacing) Go(Page.Pair, PairTime); else Go(Page.Toast, SearchTime); break;
            case Act.Logs: ask(Ask.Logs); if (Page == Page.Status) Hide(); break;
            case Act.Replace when needsPairing: Go(Page.Pair, Found ? null : PairTime); break;
            case Act.Replace: Replacing = true; Found = false; ask(Ask.StartReplace); Go(Page.Pair, PairTime); break;
            case Act.Quit: ask(Ask.Quit); break;
            case Act.Address: Go(Page.Address); break;
            case Act.Connect when Page == Page.Address && AddressOk:
                ask(Ask.Host);
                if (needsPairing || Replacing) Go(Page.Pair, PairTime); else Go(Page.Toast, SearchTime);
                break;
            case Act.Auto:
                if (!canAuto) break;
                Auto = !Auto;
                if (Page == Page.Status) ask(Auto ? Ask.AutoOn : Ask.AutoOff);
                break;
        }
    }
}
