# Changes the scale of the screen while the settings are open or minimized, as somebody does who goes over to
# a projector. Everything on the screen is affected, so it only runs on a machine that is made for tests.
param([string]$Exe = (Join-Path (Split-Path $PSScriptRoot) 'build\app\count-dictula.exe'))
$ErrorActionPreference = 'Stop'
if (-not $env:CI) { throw 'This changes the screen. Set CI=1 on a machine that nobody is using.' }
$trial = Join-Path (Split-Path $PSScriptRoot) 'build\trial'
New-Item -ItemType Directory -Force $trial | Out-Null
Add-Type -ReferencedAssemblies System.Drawing -TypeDefinition @'
using System; using System.Drawing; using System.Runtime.InteropServices; using System.Threading;
public static class Trial {
    static readonly int[] Scales = { 100, 125, 150, 175, 200, 225, 250, 300, 350, 400, 450, 500 };
    public struct Rect { public int Left, Top, Right, Bottom; }
    [DllImport("user32.dll")] static extern int GetDisplayConfigBufferSizes(uint flags, out uint paths, out uint modes);
    [DllImport("user32.dll")] static extern int QueryDisplayConfig(uint flags, ref uint paths, byte[] path, ref uint modes, byte[] mode, IntPtr topology);
    [DllImport("user32.dll")] static extern int DisplayConfigGetDeviceInfo(int[] packet);
    [DllImport("user32.dll")] static extern int DisplayConfigSetDeviceInfo(int[] packet);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern bool EnumDisplaySettingsW(string device, int index, byte[] mode);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int ChangeDisplaySettingsW(byte[] mode, uint flags);
    [DllImport("user32.dll")] static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr FindWindowW(string name, string title);
    [DllImport("user32.dll")] static extern bool GetClientRect(IntPtr window, out Rect rect);
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr window, out Rect rect);
    [DllImport("user32.dll")] static extern uint GetDpiForWindow(IntPtr window);
    [DllImport("user32.dll")] static extern bool ShowWindowAsync(IntPtr window, int how);
    [DllImport("user32.dll")] static extern bool PostMessageW(IntPtr window, uint message, IntPtr w, IntPtr l);

    // The size of the screen comes first: 1920 x 1080 if it can have that, otherwise the largest.
    public static string Enlarge() {
        byte[] best = null; long most = 0;
        for (int i = 0; ; i++) {
            var mode = new byte[220];
            BitConverter.GetBytes((ushort)220).CopyTo(mode, 68);
            if (!EnumDisplaySettingsW(null, i, mode)) break;
            long w = BitConverter.ToInt32(mode, 172), h = BitConverter.ToInt32(mode, 176), area = w == 1920 && h == 1080 ? long.MaxValue : w * h;
            if (area > most) { most = area; best = mode; }
        }
        int result = ChangeDisplaySettingsW(best, 0);
        return BitConverter.ToInt32(best, 172) + " x " + BitConverter.ToInt32(best, 176) + ", result " + result;
    }
    // adapter and source of the first screen
    static int[] Source() {
        uint paths, modes;
        GetDisplayConfigBufferSizes(2, out paths, out modes);
        var path = new byte[72 * paths]; var mode = new byte[64 * modes];
        if (QueryDisplayConfig(2, ref paths, path, ref modes, mode, IntPtr.Zero) != 0) throw new Exception("no screen");
        return new[] { BitConverter.ToInt32(path, 0), BitConverter.ToInt32(path, 4), BitConverter.ToInt32(path, 8) };
    }
    // lowest, current and highest scale as steps from the recommended one
    static int[] Steps() {
        var s = Source(); var packet = new[] { -3, 32, s[0], s[1], s[2], 0, 0, 0 };
        if (DisplayConfigGetDeviceInfo(packet) != 0) throw new Exception("no scale");
        return new[] { packet[5], packet[6], packet[7] };
    }
    public static int Highest() { var s = Steps(); return Scales[s[2] - s[0]]; }
    public static int Scale() { var s = Steps(); return Scales[s[1] - s[0]]; }
    public static void SetScale(int percent) {
        var s = Source(); int step = Array.IndexOf(Scales, percent) + Steps()[0];
        if (DisplayConfigSetDeviceInfo(new[] { -4, 24, s[0], s[1], s[2], step }) != 0) throw new Exception("the scale cannot be changed");
        Thread.Sleep(2500);
    }

    static IntPtr Window() { SetThreadDpiAwarenessContext((IntPtr)(-4)); return FindWindowW("BloodUiWindowClass", "Count Dictula"); }
    // width and height of the page in points, and the scale it is drawn at in percent
    public static int[] Page() {
        Rect inside; var window = Window(); double dpi = GetDpiForWindow(window);
        if (dpi == 0 || !GetClientRect(window, out inside)) return new[] { 0, 0, 0 };
        return new[] { (int)Math.Round(inside.Right * 96 / dpi), (int)Math.Round(inside.Bottom * 96 / dpi), (int)Math.Round(dpi * 100 / 96) };
    }
    public static void Show(int how) { ShowWindowAsync(Window(), how); Thread.Sleep(1500); }
    public static void ClickTray() { PostMessageW(FindWindowW("CountDictulaHost", "Count Dictula on trial"), 0x8001, IntPtr.Zero, (IntPtr)0x400); Thread.Sleep(1500); }
    public static void Picture(string file) {
        Rect r; GetWindowRect(Window(), out r);
        using (var picture = new Bitmap(r.Right - r.Left, r.Bottom - r.Top)) {
            using (var canvas = Graphics.FromImage(picture)) canvas.CopyFromScreen(r.Left, r.Top, 0, 0, picture.Size);
            picture.Save(file);
        }
    }
}
'@
$script:failed = 0
function Check($what, [int]$scale) {
    $page = [Trial]::Page()
    $ok = [math]::Abs($page[0] - 660) -le 1 -and $page[1] -ge 320 -and $page[2] -eq $scale
    if (-not $ok) { $script:failed++ }
    "$(if ($ok) { 'ok' } else { 'FAILED' }): $what ($($page[0]) x $($page[1]) points at $($page[2]) %)"
}

"the screen: $([Trial]::Enlarge())"
Start-Sleep 2
$large = [Trial]::Highest()
"scale: $([Trial]::Scale()) %, at most $large %"
if ($large -lt 150) { throw 'this screen cannot show things larger' }
[Trial]::SetScale(100)
$settings = Join-Path $trial 'screen.json'
$wav = Join-Path $trial 'sentence.wav'
[IO.File]::WriteAllText($settings, '{"shortcut": 327800, "volume": 0, "language": "en"}')
$count = Start-Process $Exe -ArgumentList '--settings', "`"$settings`"", '--microphone', "`"$wav`"" -PassThru
try {
    Start-Sleep 5
    Check 'the settings open' 100
    $tall = [Trial]::Page()[1]

    [Trial]::SetScale($large)
    Check 'the screen changes while they are open' $large
    [Trial]::SetScale(100)
    Check 'and back' 100

    [Trial]::Show(6)
    [Trial]::SetScale($large)
    [Trial]::Show(9)
    Check 'the screen changes while they are minimized' $large
    [Trial]::Picture((Join-Path $trial 'screen-large.png'))
    [Trial]::Show(6)
    [Trial]::SetScale(100)
    [Trial]::ClickTray()
    Check 'and back, opened from the tray' 100
    [Trial]::Picture((Join-Path $trial 'screen-small.png'))
    if ([Trial]::Page()[1] -ne $tall) { $script:failed++; "FAILED: they are as tall as before ($tall points)" } else { 'ok: they are as tall as before' }
} finally {
    Stop-Process -Id $count.Id -Force -ErrorAction SilentlyContinue
}
if ($script:failed) { throw "$script:failed failed" }
