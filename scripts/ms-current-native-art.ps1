# Draft-only Windows Store artwork harness. Run only on a disposable native Windows user.
[CmdletBinding()]
param(
  [Parameter(Mandatory)][string]$Installer,
  [Parameter(Mandatory)][ValidatePattern('^[a-f0-9]{64}$')][string]$Sha256,
  [Parameter(Mandatory)][string]$SourceSha,
  [Parameter(Mandatory)][string]$SeedRoot,
  [Parameter(Mandatory)][string]$AnchorFile,
  [Parameter(Mandatory)][string]$Output,
  [string[]]$Only = @(),
  [switch]$WindowsAppLockPrepared
)
$ErrorActionPreference = 'Stop'
if (-not $IsWindows -or $env:TLV_DISPOSABLE_SCREENSHOT_USER -ne 'verified-disposable') { throw 'Requires a disposable Windows capture user.' }
. (Join-Path $PSScriptRoot 'store-launch-lineage.ps1')
$probe = Join-Path $PSScriptRoot 'ms-native-art-jab.py'
$capture = Get-Content -Raw -Encoding utf8 $anchorFile | ConvertFrom-Json -AsHashtable
if ($capture.source -ne $SourceSha -or $capture.locales.Count -ne 25) { throw 'Locale proof revision mismatch.' }
$Installer = (Get-Item -LiteralPath $Installer).FullName
$Output = (New-Item -ItemType Directory -Path $Output -Force).FullName
if ((Get-FileHash -LiteralPath $Installer -Algorithm SHA256).Hash.ToLowerInvariant() -ne $Sha256) { throw 'Installer hash mismatch.' }
$sig = Get-AuthenticodeSignature -FilePath $Installer
if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notmatch 'O=Little Bird Trading LLC') { throw 'Installer signer mismatch.' }
$installDir = Join-Path $env:LOCALAPPDATA 'The Long View'
if (Test-Path $installDir) { throw 'Start clean, with no pre-existing installed app.' }
$rc = (Start-Process -PassThru -Wait -FilePath $Installer -ArgumentList '/quiet /norestart TLV_STORE=1').ExitCode
if ($rc -ne 0) { throw "Silent Store installation failed: $rc" }
if ((Get-ItemPropertyValue -LiteralPath HKCU:\Software\TheLongView -Name Distribution) -ne 'store') { throw 'Expected Store distribution marker.' }
$script:exe = (Get-Item -LiteralPath (Join-Path $installDir 'The Long View.exe')).FullName
$rules = @()
$pref = 'HKCU:\Software\JavaSoft\Prefs\com\thelongviewapp\desktop\display'
New-Item -Path $pref -Force | Out-Null
New-ItemProperty -Path $pref -Name 'first/Offer.shown' -Value 'true' -PropertyType String -Force | Out-Null
[Console]::OutputEncoding = [Text.UTF8Encoding]::new()
$env:PYTHONIOENCODING = 'utf-8'
Add-Type -AssemblyName System.Windows.Forms,System.Drawing
Add-Type @"
using System;
using System.Runtime.InteropServices;
public class TLVNativeArt {
 [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
 [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
 [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint p);
 [DllImport("user32.dll")] public static extern IntPtr GetAncestor(IntPtr h, uint flags);
 [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
 [DllImport("user32.dll")] public static extern bool GetClientRect(IntPtr h, out RECT r);
 [DllImport("user32.dll")] public static extern bool ClientToScreen(IntPtr h, ref POINT p);
 [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h,IntPtr z,int x,int y,int w,int g,uint f);
 [DllImport("user32.dll")] public static extern bool SetCursorPos(int x,int y);
 [DllImport("user32.dll")] public static extern void mouse_event(uint f,uint x,uint y,uint d,UIntPtr e);
 [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left,Top,Right,Bottom; }
 [StructLayout(LayoutKind.Sequential)] public struct POINT { public int X,Y; }
}
"@
function Use-Window([IntPtr]$Handle) {
  if ($Handle -eq [IntPtr]::Zero) { throw 'No Windows app window.' }
  [uint32]$owner = 0
  [void][TLVNativeArt]::GetWindowThreadProcessId($Handle, [ref]$owner)
  if ($owner -ne $script:appProcess.Id) { throw 'Foreground window is not owned by the installed app.' }
  $script:hwnd = $Handle
}
function Get-Client {
  $c = New-Object TLVNativeArt+RECT
  $p = New-Object TLVNativeArt+POINT
  if (-not [TLVNativeArt]::GetClientRect($script:hwnd,[ref]$c) -or -not [TLVNativeArt]::ClientToScreen($script:hwnd,[ref]$p)) { throw 'No client geometry.' }
  return @{x=$p.X;y=$p.Y;w=$c.Right;h=$c.Bottom}
}
function Get-ArtifactViewport([hashtable]$Owner, [hashtable]$Work) {
  # Keep the live dialog at the actual owner size if it fits. Only move/size
  # the Windows dialog; never crop or fill the returned screenshot.
  $w = [Math]::Min($Owner.w,$Work.w)
  $h = [Math]::Min($Owner.h,$Work.h)
  $x = [Math]::Max($Work.x,[Math]::Min($Owner.x,$Work.x+$Work.w-$w))
  $y = [Math]::Max($Work.y,[Math]::Min($Owner.y,$Work.y+$Work.h-$h))
  if ($w -lt 500 -or $h -lt 380) { throw 'Native Windows working area cannot fit a store test dialog' }
  return @{ x=$x; y=$y; w=$w; h=$h }
}
function Fit-CravingDialog([IntPtr]$Owner) {
  if ([TLVNativeArt]::GetForegroundWindow() -ne $script:hwnd) { throw 'Craving dialog is not foreground' }
  $before = Get-Client
  $work = [Windows.Forms.Screen]::FromHandle($Owner).WorkingArea
  if ($script:hwnd -ne $Owner) {
    $rootOwner = [TLVNativeArt]::GetAncestor($script:hwnd,3) # GA_ROOTOWNER
    if ($rootOwner -ne $Owner) { throw 'Not the real owned Craving dialog of this Store window' }
    $r = New-Object TLVNativeArt+RECT
    if (-not [TLVNativeArt]::GetWindowRect($Owner,[ref]$r)) { throw 'Cannot measure the actual owner window' }
    $desired = Get-ArtifactViewport @{x=$r.Left;y=$r.Top;w=$r.Right-$r.Left;h=$r.Bottom-$r.Top} @{x=$work.X;y=$work.Y;w=$work.Width;h=$work.Height}
    if (-not [TLVNativeArt]::SetWindowPos($script:hwnd,[IntPtr]::Zero,$desired.x,$desired.y,$desired.w,$desired.h,0x0014)) { throw 'Could not fit actual Craving dialog to Windows working area' }
    Start-Sleep -Milliseconds 700
    Use-Window $script:hwnd
  }
  $after = Get-Client
  [ordered]@{ beforeClient=$before; afterClient=$after; workArea=@{x=$work.X;y=$work.Y;w=$work.Width;h=$work.Height}; separateOwnedDialog=($script:hwnd -ne $Owner) } |
    ConvertTo-Json -Depth 4 | Set-Content -Encoding utf8 (Join-Path $script:dest '03-craving-geometry.json')
}
function Find-Label([string]$Name) {
  $out = @(& python $probe --bound-hwnd ($script:hwnd.ToInt64()) --bound-pid $script:appProcess.Id --settle-seconds 1 --rect $Name)
  if ($LASTEXITCODE -ne 0) { throw "No showing localized anchor: $Name" }
  $line = $out | Where-Object { $_.StartsWith('MATCHES=') } | Select-Object -Last 1
  if (-not $line) { throw 'No structured accessible bounds.' }
  return @($line.Substring(8) | ConvertFrom-Json)
}
function Use-Label([string]$Name) {
  if ([TLVNativeArt]::GetForegroundWindow() -ne $script:hwnd) { throw 'Refusing click: app is not foreground.' }
  $c = Get-Client
  $inside = @(Find-Label $Name | Where-Object {
    $_.x + $_.width / 2 -ge $c.x -and $_.x + $_.width / 2 -lt ($c.x+$c.w) -and
    $_.y + $_.height / 2 -ge $c.y -and $_.y + $_.height / 2 -lt ($c.y+$c.h)
  })
  $button = @($inside | Where-Object { $_.action -or $_.role -match 'button' })
  if ($button.Count -gt 0) { $inside = $button }
  if ($inside.Count -ne 1) { throw "Ambiguous control: $Name ($($inside.Count))" }
  $r = $inside[0]
  [void][TLVNativeArt]::SetCursorPos([int]($r.x+$r.width/2),[int]($r.y+$r.height/2))
  [TLVNativeArt]::mouse_event(2,0,0,0,[UIntPtr]::Zero)
  [TLVNativeArt]::mouse_event(4,0,0,0,[UIntPtr]::Zero)
  Start-Sleep -Milliseconds 500
}
function Save-Frame([string]$Slot,[string]$Anchor) {
  if ([TLVNativeArt]::GetForegroundWindow() -ne $script:hwnd) { throw "Refusing frame outside the foreground app: $Slot" }
  $nodes = @(Find-Label $Anchor)
  if (-not $nodes.Count) { throw "Missing visible runtime text in $Slot" }
  $tree = @(& python $probe --bound-hwnd ($script:hwnd.ToInt64()) --bound-pid $script:appProcess.Id --settle-seconds 1 --print-limit 600 --min-named 4 --no-require-button)
  if ($LASTEXITCODE -ne 0 -or -not ($tree -match [Regex]::Escape($nodes[0].name))) { throw "Missing accessible runtime proof: $Slot" }
  $c = Get-Client
  $screen = [Windows.Forms.Screen]::FromHandle($script:hwnd).Bounds
  if ($c.w -lt 500 -or $c.h -lt 380 -or $c.x -lt $screen.Left -or $c.y -lt $screen.Top -or ($c.x+$c.w) -gt $screen.Right -or ($c.y+$c.h) -gt $screen.Bottom) { throw "Bad client geometry: $Slot" }
  if ([TLVNativeArt]::GetForegroundWindow() -ne $script:hwnd) { throw "Foreground changed during proof: $Slot" }
  $bmp = [Drawing.Bitmap]::new($c.w,$c.h)
  $g = [Drawing.Graphics]::FromImage($bmp)
  try {
    $g.CopyFromScreen($c.x,$c.y,0,0,$bmp.Size)
    $bmp.Save((Join-Path $script:dest "$Slot.png"),[Drawing.Imaging.ImageFormat]::Png)
  } finally { $g.Dispose(); $bmp.Dispose() }
  $tree | Set-Content -Encoding utf8 (Join-Path $script:dest "$Slot-jab.txt")
}
function Stop-Sample {
  if (-not $script:artLaunch) { return }
  $stop = @(Get-TlvExactProcesses $script:exe)
  $ids = @($stop | Select-Object -ExpandProperty Id)
  foreach ($prior in $stop) {
    if (-not ($script:artLaunch.Processes | Where-Object { $_.Id -eq $prior.Id -and $_.StartTime -eq $prior.StartTime })) { throw 'Unexpected installed process when closing the capture sample.' }
    try { Stop-Process -Id $prior.Id -Force -ErrorAction Stop }
    catch { if (-not (Test-TlvOwnedStopRace -StopError $_ -ProcessId $prior.Id)) { throw } }
  }
  if ($ids.Count) { Wait-Process -Id $ids -Timeout 15 -ErrorAction SilentlyContinue }
  if (@(Get-TlvExactProcesses $script:exe).Count -gt 0) { throw 'Capture sample did not fully stop.' }
  $script:artLaunch = $null
}
function Start-Sample([string]$Tag) {
  if (@(Get-TlvExactProcesses $script:exe).Count -ne 0) { throw 'An unowned pre-existing capture sample is running.' }
  $started = Start-Process $script:exe -PassThru
  for ($i=0; $i -lt 45; $i++) {
    $started.Refresh()
    if ($started.HasExited) { throw "Installed process exited: $Tag." }
    if (@(Get-TlvExactProcesses $script:exe | Where-Object { $_.MainWindowHandle -ne [IntPtr]::Zero }).Count -gt 0) { break }
    Start-Sleep -Seconds 1
  }
  $script:artLaunch = Get-TlvLaunchSnapshot $script:exe $started.Id
  $script:appProcess = $script:artLaunch.Window
  Use-Window $script:appProcess.MainWindowHandle
  $a = [Windows.Forms.Screen]::FromHandle($script:hwnd).WorkingArea
  [void][TLVNativeArt]::SetWindowPos($script:hwnd,[IntPtr]::Zero,$a.X,$a.Y,[Math]::Min(1360,$a.Width-8),[Math]::Min(942,$a.Height-8),0x0040)
  [void][TLVNativeArt]::SetForegroundWindow($script:hwnd)
  Start-Sleep -Seconds 2
}

try {
  $programs = @($script:exe) + @(Get-ChildItem -Path $installDir -Recurse -File -Include 'LongViewHelper.exe','java.exe','javaw.exe' | ForEach-Object FullName)
  foreach ($program in $programs) {
    $rule = New-NetFirewallRule -DisplayName 'The Long View isolated artwork QA' -Direction Outbound -Program $program -Action Block
    $rules += $rule.Name
  }
  $targets = if ($Only.Count) { $Only } else { $capture.locales.Keys }
  foreach ($target in $targets) {
    $l = $capture.locales[$target]
    if (-not $l) { throw "Unrecognized Store locale: $target" }
    $script:dest = (New-Item -ItemType Directory -Path (Join-Path $Output $target) -Force).FullName
    $fixture = Join-Path $SeedRoot $l.app
    $env:THE_LONG_VIEW_DESKTOP_DATA_DIR = (New-Item -ItemType Directory -Path (Join-Path $env:TEMP "tlv-native-art-$([guid]::NewGuid().ToString('N'))")).FullName
    foreach ($name in @('state.json','reason-photo.jpg')) {
      Copy-Item -LiteralPath (Join-Path $fixture $name) -Destination $env:THE_LONG_VIEW_DESKTOP_DATA_DIR
    }
    $lng,$country=$l.java.Split('-')
    $env:JAVA_TOOL_OPTIONS="-Duser.language=$lng -Duser.country=$country"
    if (-not $WindowsAppLockPrepared) {
    try {
      Start-Sample $target
      $main = $script:hwnd
      # The English Today frame is already visually verified. The Craving
      # capture path is deliberately excluded pending a genuine unclipped view.
      [void](Find-Label $l.labels["I’m feeling a craving"])
      if ($target -cne 'en-us') {
        Save-Frame '01-today' $l.labels["I’m feeling a craving"]
      }
      Use-Label $l.labels.Progress
      # Progress.StatRow displays the localized dictionary value uppercased
      # with L10n.locale. These pilot cultures match its JVM casing here.
      $wonBack = $l.labels['Won back'].ToUpper([Globalization.CultureInfo]::GetCultureInfo($l.app))
      Save-Frame '04-history' $wonBack
      Use-Label $l.labels['Money Saved']
      Save-Frame '06-money' $l.labels['What your habit costs']
      Use-Label $l.labels.Settings
      Use-Label ($l.labels['Your baseline']+'*')
      [void](Find-Label ('⭐ '+$l.labels['Please leave a Microsoft Store Review']))
      Save-Frame '07-habits' $l.labels['Nicotine pouches']
    } finally {
      Stop-Sample
    }
      '09 requires genuine Windows Hello on a prepared disposable user; not captured.' | Set-Content (Join-Path $script:dest '09-open.txt')
    } else {
      # A prepared host must have the real lock already enabled through the installed app.
      # No firmware, credentials, entitlement seeds, verification bypass or fake lock pixels.
      try {
        Start-Sample "$target App lock"
        Save-Frame '09-app-lock' $l.labels.Unlock
      } finally {
        Stop-Sample
      }
    }
  }
} finally {
  foreach ($rule in $rules) { Remove-NetFirewallRule -Name $rule }
}
