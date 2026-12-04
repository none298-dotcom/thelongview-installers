param([Parameter(Mandatory)][string]$DiagnosticDirectory,
      [Parameter(Mandatory)][string]$ExpectedMediaPath,
      [Parameter(Mandatory)][string]$EvidenceFile)
$log = @(
  foreach ($name in @('intro-stdout.txt','intro-stderr.txt')) {
    $path = Join-Path $DiagnosticDirectory $name
    if (Test-Path -LiteralPath $path) {
      Get-Content -LiteralPath $path -ErrorAction SilentlyContinue
    }
  }
)
$fixtureOption = '-Dthelongview.testIntroVideo=' + $ExpectedMediaPath
$inOptions = [bool]($log | Where-Object { "$_".StartsWith('Picked up JAVA_TOOL_OPTIONS:') -and "$_".Contains($fixtureOption) })
# Report only categories, never any line, environment value, file path, name or raw event.
$reasons = @()
$started = $false
$queue = Join-Path $DiagnosticDirectory 'stats-queue.jsonl'
if (Test-Path -LiteralPath $queue) {
  foreach ($line in (Get-Content -LiteralPath $queue -ErrorAction SilentlyContinue)) {
    try { $row = $line | ConvertFrom-Json -ErrorAction Stop } catch { continue }
    if ($row.event -ceq 'intro_video_started') { $started = $true }
    if ($row.event -ceq 'intro_video_fallback') {
      $reason = [string]$row.props.reason
      if ($reason -cin @('not_ready','stalled','error')) { $reasons += $reason }
      else { $reasons += 'other_redacted' }
    }
  }
}
[ordered]@{
  fixtureJvmOptionObserved = $inOptions
  jvmArgumentTraceObserved = [bool]($log | Where-Object { "$_" -match '\[trace\]\[arguments\]' })
  mediaRuntimeFailureObserved = [bool]($log | Where-Object { "$_" -match 'ERROR_MEDIA_|MediaException:|Could not create player|MediaPlayer error' })
  introStartedOnOfflineFixtureObserved = $started
  introFallbackReasons = @($reasons | Sort-Object -Unique)
} | ConvertTo-Json -Compress | Set-Content -LiteralPath $EvidenceFile -Encoding UTF8
