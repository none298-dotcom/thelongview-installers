# Use only in an isolated Windows QA session with an already signed installed EXE,
# the app and helper blocked from egress, and fresh English onboarding visible.
# Probe is the strict PID/HWND-bound scratch jab-probe.py, not the unbound legacy probe.
param(
 [Parameter(Mandatory)][string]$InstalledExe,
 [Parameter(Mandatory)][int]$ExpectedProcessId,
 [Parameter(Mandatory)][long]$ExpectedHwnd,
 [Parameter(Mandatory)][string]$Probe,
 [Parameter(Mandatory)][string]$Evidence,
 [ValidateSet('Enter','Space')][string]$Activation = 'Enter'
)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
if (Test-Path $Evidence) { throw 'Supply a fresh QA evidence directory' }
New-Item -Path $Evidence -ItemType Directory | Out-Null
Add-Type @"
using System;
using System.Runtime.InteropServices;
public static class TLVNativeKeyboard {
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll")] public static extern void keybd_event(byte key, byte scan, uint flags, UIntPtr extra);
}
"@
$h = [IntPtr]$ExpectedHwnd
$exe = [IO.Path]::GetFullPath($InstalledExe)
$bound = @('--hwnd', "$ExpectedHwnd", '--pid', "$ExpectedProcessId", '--settle-seconds', '1')
function AssertTarget {
  $proc = Get-Process -Id $ExpectedProcessId -ErrorAction Stop
  if (-not $proc.Path -or [IO.Path]::GetFullPath($proc.Path) -ine $exe) { throw 'Installed executable mismatch' }
  [uint32]$owner = 0
  [void][TLVNativeKeyboard]::GetWindowThreadProcessId($h, [ref]$owner)
  if ($owner -ne $ExpectedProcessId -or [TLVNativeKeyboard]::GetForegroundWindow() -ne $h) {
    throw "Refusing key input: expected foreground HWND=$h PID=$ExpectedProcessId; owner PID=$owner"
  }
}
function WriteTree([string]$name) {
  AssertTarget
  $lines = @(& python $Probe @bound --min-named 2 2>&1)
  $code = $LASTEXITCODE
  $lines | Set-Content -Encoding utf8 (Join-Path $Evidence "$name.txt")
  if ($code -ne 0) { throw "Bound tree failed: $name" }
  return $lines
}
function Press([byte]$key) {
  AssertTarget
  [TLVNativeKeyboard]::keybd_event($key, 0, 0, [UIntPtr]::Zero)
  Start-Sleep -Milliseconds 90
  [TLVNativeKeyboard]::keybd_event($key, 0, 2, [UIntPtr]::Zero)
  Start-Sleep -Milliseconds 350
}
function IsFocusedSkip($tree) {
  return [bool]($tree | Where-Object { "$_" -match "push button +name='Skip' +states=.*(?:,|=)focused(?:,|$)" })
}
$initial = WriteTree '00-before'
if (-not ($initial | Select-String -SimpleMatch "name='Introduction video'")) { throw 'Fresh Intro not present' }
$found = IsFocusedSkip $initial
for ($n = 1; -not $found -and $n -le 12; $n++) {
  Press 0x09
  $found = IsFocusedSkip (WriteTree ('01-tab-{0:D2}' -f $n))
}
if (-not $found) { throw 'Keyboard Tab traversal did not prove actual focus on named Skip' }
$key = if ($Activation -eq 'Enter') { 0x0D } else { 0x20 }
Press $key
for ($n = 1; $n -le 8; $n++) {
  $tree = WriteTree ('02-after-{0:D2}' -f $n)
  if (($tree | Select-String -SimpleMatch "name='Choose your photo'") -and
      -not ($tree | Select-String -SimpleMatch "name='Introduction video'")) {
    "Verified keyboard $Activation at focused Skip reached real Photo screen" |
      Set-Content -Encoding utf8 (Join-Path $Evidence 'PASS.txt')
    exit 0
  }
  Start-Sleep -Seconds 1
}
throw "Keyboard $Activation at focused Skip did not prove the transition"
