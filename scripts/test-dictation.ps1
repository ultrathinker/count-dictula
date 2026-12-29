# Dictates a recorded sentence into a window of its own, with real key presses. It takes the keyboard, the
# clipboard and the screen for half a minute, so it is meant for a machine that nobody is using.
param([string]$Exe = (Join-Path (Split-Path $PSScriptRoot) 'build\app\count-dictula.exe'))
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$trial = Join-Path $root 'build\trial'
New-Item -ItemType Directory -Force $trial | Out-Null
$settings = Join-Path $trial 'settings.json'
$wav = Join-Path $trial 'sentence.wav'
Add-Type -AssemblyName System.Windows.Forms, System.Speech
Add-Type -Namespace Trial -Name Win -MemberDefinition @'
[DllImport("user32.dll")] public static extern void keybd_event(byte key, byte scan, uint flags, System.UIntPtr extra);
[DllImport("user32.dll")] public static extern void mouse_event(uint flags, uint x, uint y, uint data, System.UIntPtr extra);
[DllImport("user32.dll")] public static extern System.IntPtr GetForegroundWindow();
[DllImport("user32.dll")] public static extern bool SetForegroundWindow(System.IntPtr window);
[DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern System.IntPtr FindWindowW(string name, string title);
[DllImport("user32.dll")] public static extern bool IsWindowVisible(System.IntPtr window);
[DllImport("user32.dll")] public static extern bool PostMessageW(System.IntPtr window, uint message, System.IntPtr w, System.IntPtr l);
'@

function Assert($ok, $what) { if (-not $ok) { throw "FAILED: $what" }; "ok: $what" }
function Wait-For([scriptblock]$done, [int]$seconds) {
    $watch = [Diagnostics.Stopwatch]::StartNew()
    while ($watch.Elapsed.TotalSeconds -lt $seconds) {
        [Windows.Forms.Application]::DoEvents()
        if (& $done) { return $true }
        Start-Sleep -Milliseconds 20
    }
    return $false
}
function Press([byte[]]$keys) {
    foreach ($key in $keys) { [Trial.Win]::keybd_event($key, 0, 0, [UIntPtr]::Zero) }
    [array]::Reverse($keys)
    foreach ($key in $keys) { [Trial.Win]::keybd_event($key, 0, 2, [UIntPtr]::Zero) }
}
# Tells the program that the screen was locked (7) or unlocked (8).
function Send-Session([int]$what) {
    $window = [Trial.Win]::FindWindowW('CountDictulaHost', 'Count Dictula on trial')
    [Trial.Win]::PostMessageW($window, 0x2B1, [IntPtr]$what, [IntPtr]::Zero) | Out-Null
}
function Click-Forward {
    [Trial.Win]::mouse_event(0x80, 0, 0, 2, [UIntPtr]::Zero)
    [Trial.Win]::mouse_event(0x100, 0, 0, 2, [UIntPtr]::Zero)
}
function Listening {
    $window = [Trial.Win]::FindWindowW('BloodUiWindowClass', 'Count Dictula is listening')
    $window -ne [IntPtr]::Zero -and [Trial.Win]::IsWindowVisible($window)
}

$voice = New-Object System.Speech.Synthesis.SpeechSynthesizer
$voice.SetOutputToWaveFile($wav, (New-Object System.Speech.AudioFormat.SpeechAudioFormatInfo 16000, Sixteen, Mono))
$voice.Speak('Good evening. I will write down every word you say.')
$voice.Dispose()
# Ctrl + Alt + F9 or the right Alt, and the text does not stay on the clipboard.
[IO.File]::WriteAllText($settings, '{"shortcut": 327800, "hold": "RightAlt", "enter": "Forward", "keep": false, "volume": 0, "language": "ru,en"}')

$form = New-Object Windows.Forms.Form
$form.Text = 'Count Dictula trial'
$form.TopMost = $true
$box = New-Object Windows.Forms.TextBox
$box.Dock = 'Fill'
$box.Multiline = $true
$form.Controls.Add($box)
$script:enters = 0
$script:atEnter = ''
$box.Add_KeyDown({ if ($_.KeyCode -eq 'Return') { $script:enters++; $script:atEnter = $box.Text } })
$form.Show()
$count = Start-Process $Exe -ArgumentList '--tray', '--settings', "`"$settings`"", '--microphone', "`"$wav`"" -PassThru
try {
    Start-Sleep 6
    [Trial.Win]::SetForegroundWindow($form.Handle) | Out-Null
    $form.Activate()
    $box.Focus() | Out-Null
    Assert (Wait-For { [Trial.Win]::GetForegroundWindow() -eq $form.Handle } 5) 'the trial window has the keyboard'
    [Windows.Forms.Clipboard]::SetText('something from before')
    $shortcut = 0x11, 0x12, 0x78

    Press $shortcut
    Assert (Wait-For { Listening } 5) 'the shortcut starts listening'
    Wait-For { $false } 5 | Out-Null
    Press 0x0D
    Assert (Wait-For { $box.Text -match 'write down every word' } 15) "Enter writes the text, in the language that was spoken: $($box.Text)"
    Wait-For { $false } 1 | Out-Null
    Assert ($script:enters -eq 0) 'Enter itself does not reach the window'
    Assert ([Windows.Forms.Clipboard]::GetText() -eq 'something from before') 'the clipboard has its old contents'
    Assert (-not (Listening)) 'the overlay is gone'

    $box.Text = ''
    Press $shortcut
    Wait-For { $false } 3 | Out-Null
    Press 0x1B
    Assert (-not (Wait-For { $box.Text } 3)) 'Esc forgets what was said'

    Press $shortcut
    Wait-For { $false } 5 | Out-Null
    Press $shortcut
    Assert (Wait-For { $box.Text -match 'write down every word' } 15) 'the shortcut stops and writes, too'
    Press 0x0D
    Assert (Wait-For { $script:enters -eq 1 } 3) 'afterwards Enter is an ordinary key'

    Click-Forward
    Assert (Wait-For { $script:enters -eq 2 } 3) 'the mouse button presses Enter'

    $box.Text = ''
    Press $shortcut
    Wait-For { $false } 5 | Out-Null
    Click-Forward
    Assert (Wait-For { $script:enters -eq 3 } 15) 'while listening the mouse button writes and presses Enter'
    Assert ($script:atEnter -match 'write down every word') 'the text is there before Enter'

    $box.Text = ''
    Press $shortcut
    Wait-For { $false } 5 | Out-Null
    Press $shortcut
    Click-Forward
    Assert (Wait-For { $script:enters -eq 4 } 15) 'the mouse button right after the shortcut presses Enter'
    Assert ($script:atEnter -match 'write down every word') 'and even then the text comes first'
    Wait-For { $false } 1 | Out-Null
    Assert ($script:enters -eq 4) 'each click is one Enter'

    $box.Text = ''
    [Trial.Win]::keybd_event(0xA5, 0, 1, [UIntPtr]::Zero)
    Wait-For { $false } 5 | Out-Null
    Press 0x0D
    $wrote = Wait-For { $box.Text -match 'write down every word' } 15
    [Trial.Win]::keybd_event(0xA5, 0, 3, [UIntPtr]::Zero)
    Assert $wrote 'Enter writes the text while the hold key is still down'
    Wait-For { $false } 1 | Out-Null
    Assert ($script:enters -eq 4) 'and does not reach the window either'

    $box.Text = ''
    Press $shortcut
    Wait-For { $false } 5 | Out-Null
    Send-Session 7
    Assert (Wait-For { $box.Text -match 'write down every word' } 15) 'locking the screen ends the recording'
    Send-Session 8
    Wait-For { $false } 1 | Out-Null
    $box.Text = ''
    Press $shortcut
    Assert (Wait-For { Listening } 5) 'the shortcut still works after unlocking'
    Press 0x1B

    # Without --tray and without settings, as at the very first start.
    $first = Join-Path $trial 'first\settings.json'
    New-Item -ItemType Directory -Force (Split-Path $first) | Out-Null
    if (Test-Path $first) { Clear-Content $first }
    $other = Start-Process $Exe -ArgumentList '--settings', "`"$first`"", '--microphone', "`"$wav`"" -PassThru
    $saved = Wait-For { (Test-Path $first) -and (Get-Content -Raw $first) -match 'shortcut' } 10
    Stop-Process -Id $other.Id -Force
    Assert $saved 'the first start leaves settings behind'
} finally {
    $form.Close()
    Stop-Process -Id $count.Id -Force -ErrorAction SilentlyContinue
}
