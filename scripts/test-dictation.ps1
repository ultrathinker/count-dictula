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
[DllImport("user32.dll")] public static extern System.IntPtr GetForegroundWindow();
[DllImport("user32.dll")] public static extern bool SetForegroundWindow(System.IntPtr window);
[DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern System.IntPtr FindWindowW(string name, string title);
[DllImport("user32.dll")] public static extern bool IsWindowVisible(System.IntPtr window);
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
function Listening {
    $window = [Trial.Win]::FindWindowW('BloodUiWindowClass', 'Count Dictula is listening')
    $window -ne [IntPtr]::Zero -and [Trial.Win]::IsWindowVisible($window)
}

$voice = New-Object System.Speech.Synthesis.SpeechSynthesizer
$voice.SetOutputToWaveFile($wav, (New-Object System.Speech.AudioFormat.SpeechAudioFormatInfo 16000, Sixteen, Mono))
$voice.Speak('Good evening. I will write down every word you say.')
$voice.Dispose()
# Ctrl + Alt + F9, and the text does not stay on the clipboard.
[IO.File]::WriteAllText($settings, '{"shortcut": 327800, "hold": "Off", "keep": false, "volume": 0, "language": "ru,en"}')

$form = New-Object Windows.Forms.Form
$form.Text = 'Count Dictula trial'
$form.TopMost = $true
$box = New-Object Windows.Forms.TextBox
$box.Dock = 'Fill'
$box.Multiline = $true
$form.Controls.Add($box)
$script:enters = 0
$box.Add_KeyDown({ if ($_.KeyCode -eq 'Return') { $script:enters++ } })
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
} finally {
    $form.Close()
    Stop-Process -Id $count.Id -Force -ErrorAction SilentlyContinue
}
