param(
  [Parameter(Mandatory)][string]$InstalledExe,
  [Parameter(Mandatory)][int]$LaunchId,
  [Parameter(Mandatory)][string]$Evidence,
  [ValidateRange(4,1000)][int]$MinNamed = 4
)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
. "$PSScriptRoot/store-launch-lineage.ps1"
$exe = [IO.Path]::GetFullPath($InstalledExe)
if (-not (Test-Path -LiteralPath $exe)) { throw 'Expected exact installed executable' }
$snapshot = Get-TlvLaunchSnapshot $exe $LaunchId
$target = $snapshot.Window
[long]$hwnd = $target.MainWindowHandle
[int]$targetPid = $target.Id
Add-Type @"
using System;
using System.Runtime.InteropServices;
public static class TLVOfflinePhotoForeground {
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
}
"@
if ([TLVOfflinePhotoForeground]::GetForegroundWindow() -ne [IntPtr]$hwnd) {
  [void][TLVOfflinePhotoForeground]::SetForegroundWindow([IntPtr]$hwnd)
  Start-Sleep -Milliseconds 400
}
for ($i = 1; $i -le 10; $i++) {
  [uint32]$owner = 0
  [void][TLVOfflinePhotoForeground]::GetWindowThreadProcessId([IntPtr]$hwnd,[ref]$owner)
  $proc = Get-Process -Id $targetPid -ErrorAction Stop
  if ($owner -ne $targetPid -or -not [TLVOfflinePhotoForeground]::IsWindowVisible([IntPtr]$hwnd) -or
      [TLVOfflinePhotoForeground]::GetForegroundWindow() -ne [IntPtr]$hwnd -or
      -not $proc.Path -or [IO.Path]::GetFullPath($proc.Path) -ine $exe -or $proc.StartTime -ne $target.StartTime) {
    throw 'Offline Photo probe lost the exact foreground installed instance'
  }
  $tree = @(& python -X utf8 "$PSScriptRoot/jab-probe.py" --hwnd $hwnd --pid $targetPid --min-named $MinNamed --settle-seconds 1 2>&1)
  $result = $LASTEXITCODE
  $tree | Set-Content -Encoding utf8 (Join-Path $Evidence ("offline-photo-tree-{0:D2}.txt" -f $i))
  if ($result -eq 0 -and (Test-TlvOfflinePhotoTree $tree)) {
    $tree | Write-Host
    Write-Host 'Verified actual accessible Photo in the ordinary offline installed launch.'
    exit 0
  }
  if ($i -lt 10) { Start-Sleep -Seconds 2 }
}
$tree | Write-Host
throw 'Ordinary offline installed launch never exposed the enabled Photo button in 10 bound JAB observations'
