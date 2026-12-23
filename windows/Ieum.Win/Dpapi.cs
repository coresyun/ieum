using System.Runtime.InteropServices;
using System.Security.Cryptography;
using Ieum.Core;

namespace Ieum.Win;

/// <summary>윈도우에 로그인한 이 사용자만 풀 수 있게 감싼다.</summary>
sealed unsafe class DpapiProtector : IKeyProtector
{
    [StructLayout(LayoutKind.Sequential)] struct Blob { public int Size; public byte* Data; }
    const int NoUi = 1;

    [DllImport("crypt32", SetLastError = true)] static extern bool CryptProtectData(Blob* i, nint d, nint e, nint r, nint p, int f, Blob* o);
    [DllImport("crypt32", SetLastError = true)] static extern bool CryptUnprotectData(Blob* i, nint d, nint e, nint r, nint p, int f, Blob* o);
    [DllImport("kernel32")] static extern nint LocalFree(void* p);

    public byte[] Protect(byte[] d) => Call(d, protect: true);
    public byte[] Unprotect(byte[] d) => Call(d, protect: false);

    static byte[] Call(byte[] d, bool protect)
    {
        fixed (byte* p = d)
        {
            Blob input = new() { Size = d.Length, Data = p }, output;
            var ok = protect ? CryptProtectData(&input, 0, 0, 0, 0, NoUi, &output) : CryptUnprotectData(&input, 0, 0, 0, 0, NoUi, &output);
            if (!ok) throw new CryptographicException(Marshal.GetLastWin32Error());
            try { return new ReadOnlySpan<byte>(output.Data, output.Size).ToArray(); }
            finally { LocalFree(output.Data); }
        }
    }
}
