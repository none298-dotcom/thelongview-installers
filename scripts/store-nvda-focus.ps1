# Run the real NVDA screen reader against the installed app and read back what it said.
#
# jab-probe.py reads the Java Access Bridge tree the way a screen reader does. This goes one step
# further and runs an actual screen reader: NVDA starts with a silent synthesizer and IO logging,
# the app window is brought to the front, Tab moves focus, and every utterance NVDA produced is
# read from its log. The assertion is on speech, which is the thing a blind customer receives.
param(
  [string[]]$MustSay = @("Choose your photo"),
  [string[]]$MustNotSay = @("unknown"),
  [string]$OutDir = "artifacts",
  [Parameter(Mandatory)][long]$ExpectedHwnd,
  [Parameter(Mandatory)][int]$ExpectedProcessId,
  [Parameter(Mandatory)][string]$ExpectedExecutable,
  [string]$BoundProbe = "./ci/scripts/jab-probe.py"
)
$ErrorActionPreference = "Stop"
if ($ExpectedHwnd -le 0 -or $ExpectedProcessId -le 0 -or -not $ExpectedExecutable) { throw "Exact HWND, PID and executable are required together" }
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null

choco install nvda -y --no-progress | Out-Null
$nvda = @("${env:ProgramFiles(x86)}\NVDA\nvda.exe", "$env:ProgramFiles\NVDA\nvda.exe") |
        Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $nvda) { throw "NVDA did not install" }

# The runner has no audio device, so the synthesizer is silence. Speech still passes through
# NVDA's speech pipeline and is written to the log at IO level, which is what is read below.
# The welcome and usage-statistics dialogs are pre-answered so they cannot steal focus.
$cfg = Join-Path $env:APPDATA "nvda"
New-Item -ItemType Directory -Force -Path $cfg | Out-Null
@"
schemaVersion = 11
[general]
	showWelcomeDialogAtStartup = False
	playStartAndExitSounds = False
[speech]
	synth = silence
[update]
	autoCheck = False
	askedAllowUsageStats = True
	allowUsageStats = False
"@ | Set-Content -Encoding UTF8 (Join-Path $cfg "nvda.ini")

$log = Join-Path (Resolve-Path $OutDir) "nvda.log"
if (Test-Path $log) { throw "Use a fresh evidence directory for bound verification" }
Start-Process -FilePath $nvda -ArgumentList @("-m", "--log-file=$log", "--log-level=12", "--disable-addons", "-c", $cfg)
Start-Sleep -Seconds 15

Add-Type @"
using System;
using System.Runtime.InteropServices;
public static class Fg {
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern void keybd_event(byte k, byte s, uint f, UIntPtr e);
}
"@
$app = Get-Process -Id $ExpectedProcessId -ErrorAction Stop
if (-not $app.Path -or [IO.Path]::GetFullPath($app.Path) -ine [IO.Path]::GetFullPath($ExpectedExecutable)) {
  throw "Expected process executable mismatch: $($app.Path)"
}
$hwnd = [IntPtr]$ExpectedHwnd
Write-Host "Bound app window: $($app.ProcessName) '$($app.MainWindowTitle)'"
# The exact app was already foreground when Skip opened Photo. Never send Alt
# in the bound path: round 9 recorded Windows' System submenu, not Photo.
if ([Fg]::GetForegroundWindow() -ne $hwnd) {
  [void][Fg]::SetForegroundWindow($hwnd)
  Start-Sleep -Milliseconds 500
}
$PSNativeCommandUseErrorActionPreference = $false
$reached = $false
$sawUnfocused = $false
$initiallyFocused = $false
$eventSpeechFloor = 0
$need = "push button[ ]+name='Choose your photo'[ ]+states=.*(?:,|=)focused(?:,|$)"
function Assert-NvdaBoundWindow {
  [uint32]$ownerPid = 0
  [void][Fg]::GetWindowThreadProcessId($hwnd,[ref]$ownerPid)
  if ($ownerPid -ne $ExpectedProcessId -or -not [Fg]::IsWindowVisible($hwnd) -or [Fg]::GetForegroundWindow() -ne $hwnd) {
    throw 'Expected exact Photo window to remain visible and foreground during NVDA proof'
  }
}
try {
  for ($i = 0; $i -le 12; $i++) {
    Assert-NvdaBoundWindow
    $tree = @(& python -X utf8 $BoundProbe --hwnd $ExpectedHwnd --pid $ExpectedProcessId --settle-seconds 1 --min-named 2 2>&1)
    $result = $LASTEXITCODE
    $tree | Set-Content -Encoding UTF8 (Join-Path $OutDir ("nvda-focus-tree-{0:D2}.txt" -f $i))
    if ($result -ne 0 -or -not ($tree | Select-String -SimpleMatch "name='Choose your photo'")) {
      throw 'No exact bound Photo tree during NVDA proof'
    }
    $isFocused = [bool]($tree | Where-Object { "$_" -match $need })
    if ($i -eq 0) { $initiallyFocused = $isFocused }
    if (-not $isFocused) { $sawUnfocused = $true }
    if ($i -gt 0 -and $sawUnfocused -and $isFocused) { $reached = $true; break }
    if ($i -eq 12) { break }
    Assert-NvdaBoundWindow
    if (-not (Test-Path -LiteralPath $log)) { throw 'NVDA log missing before focus movement' }
    # Remember speech already present before the keystroke that must re-focus Photo.
    $eventSpeechFloor = @(Select-String -LiteralPath $log -SimpleMatch 'Speaking [').Count
    # If Photo was initially focused, first Tab away, then Shift+Tab to its actual
    # keyboard position. Otherwise Tab to it. Never accept focus present at startup.
    $reverse = $initiallyFocused -and $sawUnfocused
    if ($reverse) { [Fg]::keybd_event(0x10, 0, 0, [UIntPtr]::Zero) }
    try {
      [Fg]::keybd_event(0x09, 0, 0, [UIntPtr]::Zero)
      Start-Sleep -Milliseconds 90
      [Fg]::keybd_event(0x09, 0, 2, [UIntPtr]::Zero)
    } finally {
      if ($reverse) { [Fg]::keybd_event(0x10, 0, 2, [UIntPtr]::Zero) }
    }
    Start-Sleep -Milliseconds 600
  }
  if (-not $reached) { throw 'Real keyboard input never transitioned from unfocused to focused Photo while NVDA was running' }
  Start-Sleep -Seconds 2
  Assert-NvdaBoundWindow
} catch {
  & $nvda -q
  throw
}

& $nvda -q
Start-Sleep -Seconds 5

if (-not (Test-Path $log)) { throw "NVDA wrote no log" }
$spoken = @(Select-String -Path $log -Pattern "Speaking \[" | ForEach-Object { $_.Line })
Write-Host "NVDA spoke $($spoken.Count) time(s):"
$spoken | ForEach-Object { Write-Host "  $_" }
$spoken | Set-Content (Join-Path $OutDir "nvda-speech.txt")

$eventSpeech = @($spoken | Select-Object -Skip $eventSpeechFloor)
$eventSpeech | Set-Content -Encoding utf8 (Join-Path $OutDir "nvda-event-speech.txt")
Write-Host "Checking $($eventSpeech.Count) speech line(s) after the keyboard focus event"
$missing = $MustSay | Where-Object { $w = $_; -not ($eventSpeech | Where-Object { $_ -match [regex]::Escape($w) }) }
if ($missing) { throw "NVDA never said: $($missing -join ', ')" }
$bad = $MustNotSay | Where-Object { $w = $_; $spoken | Where-Object { $_ -match "'$([regex]::Escape($w))'" } }
if ($bad) { throw "NVDA said: $($bad -join ', ') (a focus stop with no name)" }
Write-Host "NVDA said every required phrase: $($MustSay -join ', ')"
