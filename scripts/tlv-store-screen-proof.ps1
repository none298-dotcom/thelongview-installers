$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms,System.Drawing,UIAutomationClient,UIAutomationTypes
Add-Type @"
using System; using System.Runtime.InteropServices;
public class TLVUi {
 [DllImport("user32.dll")] public static extern bool GetClientRect(IntPtr h, out RECT r);
 [DllImport("user32.dll")] public static extern bool ClientToScreen(IntPtr h, ref POINT p);
 [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
 [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr a, int x,int y,int w,int g,uint f);
 [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
 [DllImport("user32.dll")] public static extern void mouse_event(uint f,uint dx,uint dy,uint b,UIntPtr e);
 [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left,Top,Right,Bottom; }
 [StructLayout(LayoutKind.Sequential)] public struct POINT { public int X,Y; }
}
"@
$out = Join-Path $PWD 'tlv-windows-screens'
New-Item -ItemType Directory -Force $out | Out-Null
$exe = Get-Item "$env:LOCALAPPDATA\The Long View\The Long View.exe"
New-NetFirewallRule -DisplayName 'TLV isolated view fixture' -Direction Outbound -Program $exe.FullName -Action Block | Out-Null
$env:THE_LONG_VIEW_DESKTOP_DATA_DIR = Join-Path $env:RUNNER_TEMP 'tlv-fixture'
New-Item -ItemType Directory -Force $env:THE_LONG_VIEW_DESKTOP_DATA_DIR | Out-Null
function Snap([string]$prefix) {
  $r = New-Object TLVUi+RECT; [TLVUi]::GetClientRect($script:h,[ref]$r) | Out-Null
  $p = New-Object TLVUi+POINT; [TLVUi]::ClientToScreen($script:h,[ref]$p) | Out-Null
  $screen = [Windows.Forms.Screen]::PrimaryScreen.WorkingArea
  if ($r.Right -lt 750 -or $r.Bottom -lt 560 -or $p.X -lt 0 -or $p.Y -lt 0 -or $p.X+$r.Right -gt $screen.Right -or $p.Y+$r.Bottom -gt $screen.Bottom) {
    throw "Invalid client box: ($($p.X), $($p.Y)), $($r.Right)x$($r.Bottom), screen $screen"
  }
  $bmp = [Drawing.Bitmap]::new($r.Right,$r.Bottom)
  $g = [Drawing.Graphics]::FromImage($bmp)
  $g.CopyFromScreen($p.X,$p.Y,0,0,$bmp.Size)
  $bmp.Save((Join-Path $out "$prefix.png"),[Drawing.Imaging.ImageFormat]::Png)
  $g.Dispose(); $bmp.Dispose()
  $ui = [Windows.Automation.AutomationElement]::FromHandle($script:h)
  $ui.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition) |
    ForEach-Object { $_.Current | Select-Object Name, AutomationId, ControlType, BoundingRectangle, IsOffscreen } |
    ConvertTo-Json -Depth 5 | Set-Content -Encoding utf8 (Join-Path $out "$prefix-uia.json")
}
function Click([int]$x,[int]$y) {
  $p = New-Object TLVUi+POINT; $p.X=$x; $p.Y=$y
  [TLVUi]::ClientToScreen($script:h,[ref]$p) | Out-Null
  [TLVUi]::SetCursorPos($p.X,$p.Y) | Out-Null
  [TLVUi]::mouse_event(2,0,0,0,[UIntPtr]::Zero); Start-Sleep -Milliseconds 90
  [TLVUi]::mouse_event(4,0,0,0,[UIntPtr]::Zero); Start-Sleep -Seconds 2
}
$today = Get-Date
$ledger = @{}
for ($i=84; $i -ge 0; $i--) {
  $dt=$today.AddDays(-$i)
  $ledger[$dt.ToString('yyyy-MM-dd')]=@{ cigarettesSmoked=[Math]::Max(0,[Math]::Round(20*(1-(84-$i)/84*1.25))); pouches=[Math]::Max(2,[Math]::Round(6-4*(84-$i)/84)); isLogged=$true; loggedAtEpochMillis=([DateTimeOffset]$dt).ToUnixTimeMilliseconds() }
}
$state = @{
 profile=@{currentAge=42;sex='female';yearsSmoking=25.0;baselineCigarettesPerDay=20.0;extras=@(@{habit='pouches';baselinePerDay=6.0;pricePerPack=12.75;unitsPerPack=20.0})}
 ledger=$ledger; settings=@{dailyReminderTime="20:00";deadlineLocalTime="00:00";pricePerPack=12.75;cigarettesPerPack=20.0}
 trackingStartDay=$today.AddDays(-84).ToString('yyyy-MM-dd')
}
foreach($tag in @('en-US','ar-SA','el-GR')) {
  $lang,$country=$tag.Split('-')
  $env:JAVA_TOOL_OPTIONS="-Duser.language=$lang -Duser.country=$country"
  $state | ConvertTo-Json -Depth 12 | Set-Content -Encoding UTF8 (Join-Path $env:THE_LONG_VIEW_DESKTOP_DATA_DIR 'state.json')
  $p=Start-Process $exe.FullName -PassThru
  try {
    $script:h = [IntPtr]::Zero
    for ($i=0; $i -lt 45; $i++) {
      Start-Sleep -Seconds 1
      $p.Refresh()
      $items=[Windows.Automation.AutomationElement]::RootElement.FindAll([Windows.Automation.TreeScope]::Children,[Windows.Automation.Condition]::TrueCondition)
      $target=@($items | ForEach-Object { $_.Current } | Where-Object { $_.Name -match 'The Long View' -and -not $_.IsOffscreen -and $_.NativeWindowHandle -ne 0 })
      if ($target.Count -gt 0) {
        $script:h=[IntPtr]$target[0].NativeWindowHandle
        break
      }
    }
    if ($script:h -eq 0) {
      Get-Process | Where-Object { $_.Name -match 'long view|java' } | Format-Table Name,Id,MainWindowTitle,MainWindowHandle
      throw "No visible Long View window: $tag"
    }
    $bounds=[Windows.Forms.Screen]::PrimaryScreen.WorkingArea
    [TLVUi]::SetWindowPos($script:h,[IntPtr]::Zero,0,0,[Math]::Min(1160,$bounds.Width-2),[Math]::Min(805,$bounds.Height-2),0x0040) | Out-Null
    [TLVUi]::SetForegroundWindow($script:h) | Out-Null
    Start-Sleep -Seconds 3
    Snap "$tag-01-today"
    $r = New-Object TLVUi+RECT; [TLVUi]::GetClientRect($script:h,[ref]$r) | Out-Null
    $x=55; if($lang -eq 'ar') { $x=$r.Right-55 }
    Click $x ($r.Bottom-25)
    Snap "$tag-settings-store-row"
  } finally {
    Get-Process -Name "The Long View" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue; Start-Sleep -Seconds 2
  }
}
