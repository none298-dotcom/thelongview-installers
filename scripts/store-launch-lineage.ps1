# Guarded Store certification fixture only: verify the UI window's native process
# belongs to this exact installed launch even when jpackage uses a second process.
function Select-TlvInstalledWindow {
  param(
    [Parameter(Mandatory)][object[]]$ExactProcesses,
    [Parameter(Mandatory)][object[]]$Relations,
    [Parameter(Mandatory)][int]$LaunchId
  )
  if ($LaunchId -le 0 -or $ExactProcesses.Count -eq 0) { throw 'No recorded native launch to bind' }
  $relationsById = @{}
  foreach ($entry in $Relations) { $relationsById[[int]$entry.ProcessId] = [int]$entry.ParentProcessId }
  $exactById = @{}
  foreach ($entry in $ExactProcesses) { $exactById[[int]$entry.Id] = $true }
  if (-not $exactById.ContainsKey($LaunchId)) { throw 'The recorded native launch PID is not an exact installed process' }
  foreach ($entry in $ExactProcesses) {
    $cursor = [int]$entry.Id
    $seen = @{}
    while ($cursor -ne $LaunchId) {
      if ($seen.ContainsKey($cursor) -or -not $relationsById.ContainsKey($cursor)) { throw 'Unexpected process lineage at installed path' }
      $seen[$cursor] = $true
      $cursor = $relationsById[$cursor]
      if ($cursor -le 0 -or -not $exactById.ContainsKey($cursor)) { throw 'A second installed instance is outside the recorded launch' }
    }
  }
  $visible = @($ExactProcesses | Where-Object { $_.MainWindowHandle -ne [IntPtr]::Zero })
  if ($visible.Count -ne 1) { throw "Expected one installed window for the recorded launch; found $($visible.Count)" }
  return $visible[0]
}

function Get-TlvExactProcesses {
  param([Parameter(Mandatory)][string]$InstalledExe)
  Get-Process -Name 'The Long View' -ErrorAction SilentlyContinue | Where-Object {
    $_.Path -and [IO.Path]::GetFullPath($_.Path) -ieq $InstalledExe
  }
}

function Get-TlvLaunchSnapshot {
  param([Parameter(Mandatory)][string]$InstalledExe,[Parameter(Mandatory)][int]$LaunchId)
  $owned = @(Get-TlvExactProcesses $InstalledExe)
  # Restrict the CIM query to the expected image, never enumerate unrelated user processes.
  $relations = @(Get-CimInstance Win32_Process -Filter "Name='The Long View.exe'" -ErrorAction Stop)
  $rows = @($owned | ForEach-Object {
    $entry = $_
    $reported = @($relations | Where-Object { $_.ProcessId -eq $entry.Id })
    [pscustomobject]@{ Id = $entry.Id; ParentProcessId = ($reported | Select-Object -First 1 -ExpandProperty ParentProcessId); Window = $entry.MainWindowHandle }
  })
  Write-Host ("Exact installed launch {0}: {1}" -f $LaunchId, ($rows | ConvertTo-Json -Compress))
  $window = Select-TlvInstalledWindow -ExactProcesses $owned -Relations $relations -LaunchId $LaunchId
  [pscustomobject]@{ Window = $window; Processes = $owned }
}

function Test-TlvOwnedStopRace {
  param(
    [Parameter(Mandatory)][System.Management.Automation.ErrorRecord]$StopError,
    [Parameter(Mandatory)][int]$ProcessId
  )
  # Never suppress access-denied or any other stop failure. Even the specific
  # missing-process result is only benign if a fresh OS lookup confirms the PID
  # is gone; PID reuse or any still-live process must keep the gate red.
  if ($StopError.FullyQualifiedErrorId -ne 'NoProcessFoundForGivenId,Microsoft.PowerShell.Commands.StopProcessCommand') { return $false }
  try {
    [Diagnostics.Process]::GetProcessById($ProcessId).Dispose()
    return $false
  } catch [ArgumentException] {
    return $true
  }
}

function Test-TlvOfflinePhotoTree {
  param([Parameter(Mandatory)][object[]]$Tree)
  if ($Tree | Select-String -SimpleMatch "name='Introduction video'") { return $false }
  if (-not ($Tree | Select-String -Pattern "^[ ]*label[ ]+name='Why do you want to quit\?'[ ]+states=")) { return $false }
  return [bool]($Tree | Where-Object {
    "$_" -match "^[ ]*push button[ ]+name='Choose your photo'[ ]+states=(?<states>.*)$" -and
      ($Matches['states'].Trim() -split ',') -contains 'enabled' -and
      ($Matches['states'].Trim() -split ',') -contains 'showing' -and
      ($Matches['states'].Trim() -split ',') -contains 'focusable'
  })
}

function Test-TlvIntroReadyTree {
  param([Parameter(Mandatory)][object[]]$Tree)
  if ($Tree | Select-String -SimpleMatch "name='Choose your photo'") { return $false }
  if (-not ($Tree | Select-String -Pattern "^[ ]*\S.*[ ]+name='Introduction video'[ ]+states=")) { return $false }
  return [bool]($Tree | Where-Object {
    "$_" -match "^[ ]*push button[ ]+name='Skip'[ ]+states=(?<states>.*)$" -and
      ($Matches['states'].Trim() -split ',') -contains 'enabled' -and
      ($Matches['states'].Trim() -split ',') -contains 'showing' -and
      ($Matches['states'].Trim() -split ',') -contains 'focusable'
  })
}

function Get-TlvStoreLocaleAnchors {
  param([Parameter(Mandatory)][string]$Locale,[Parameter(Mandatory)][string]$Catalog)
  $required = @('Today','Settings','Please leave a Microsoft Store Review')
  $labels = @{}
  foreach ($line in Get-Content -LiteralPath $Catalog -Encoding UTF8 -ErrorAction Stop) {
    $key,$value = $line -split "`t",2
    if ($key -cnotin $required) { continue }
    if ($labels.ContainsKey($key) -or [string]::IsNullOrWhiteSpace($value)) { throw "Invalid/duplicate $key in $Locale" }
    $labels[$key] = $value
  }
  foreach ($key in $required) {
    if ($Locale -ceq 'en-US') {
      if ($labels.ContainsKey($key) -and $labels[$key] -cne $key) { throw "Wrong English control $key" }
      # The sparse en table only overrides English plurals. L10n.t returns the
      # exact source key if it has no entry; this is not a tested locale fallback.
      $labels[$key] = $key
    } elseif (-not $labels.ContainsKey($key) -or $labels[$key] -ceq $key) { throw "Missing explicit translation of $key in $Locale" }
  }
  return $labels
}

function Test-TlvVisibleNamedControl {
  param([Parameter(Mandatory)][object[]]$Tree,[Parameter(Mandatory)][string]$Name)
  $escaped = [Regex]::Escape($Name)
  return [bool]($Tree | Where-Object {
    "$_" -cmatch "^[ ]*\S.*[ ]+name='$escaped'[ ]+states=(?<states>.*)$" -and
      ($Matches['states'].Trim() -split ',') -contains 'showing' -and
      ($Matches['states'].Trim() -split ',') -contains 'focusable'
  })
}
