# Runs the demo for real and records each command with its output and time.
# A copy of svc.ps1 runs in C:\tools\svc with demo services on ports 8000 and 8080.
# The story: all services are up, the worker crashes, the supervisor restarts it.
# Writes session.json next to this script; then run render.py to draw docs\demo.png.
# Takes about three minutes. Removes C:\tools\svc when it is done.
param([string]$Demo = 'C:\tools\svc', [int]$SettleSeconds = 120)
$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
$repo = Split-Path (Split-Path $here -Parent) -Parent
if (Test-Path $Demo) { throw "$Demo already exists. Remove it or pass -Demo <folder>." }
$createdParent = -not (Test-Path (Split-Path $Demo -Parent))
New-Item -ItemType Directory "$Demo\demo" | Out-Null
Copy-Item "$repo\svc.ps1" $Demo
Copy-Item "$repo\test\fake-http.ps1", "$here\worker.ps1", "$here\tunnel.ps1" "$Demo\demo"

$http = "$Demo\demo\fake-http.ps1"
$tunnelScript = "$Demo\demo\tunnel.ps1"
@{ services = @(
    [ordered]@{ name = 'web'; command = "pwsh -NoProfile -File `"$http`" -Port 8000"; port = 8000; health = 'http://127.0.0.1:8000/'; autostart = $true; restart = $true }
    [ordered]@{ name = 'api'; command = "pwsh -NoProfile -File `"$http`" -Port 8080"; port = 8080; health = 'http://127.0.0.1:8080/healthz'; autostart = $true; restart = $true }
    [ordered]@{ name = 'worker'; command = "pwsh -NoProfile -File `"$Demo\demo\worker.ps1`""; autostart = $true; restart = $true }
    [ordered]@{ name = 'warmup'; command = 'echo cache warmed'; oneshot = $true; autostart = $true }
    [ordered]@{ name = 'tunnel'; external = $true; match = 'tunnel\.ps1'
                start = "Start-Process pwsh -ArgumentList '-NoProfile','-File','$tunnelScript' -WindowStyle Hidden"
                stop = "Get-CimInstance Win32_Process | Where-Object CommandLine -match 'tunnel\.ps1' | ForEach-Object { Stop-Process -Id `$_.ProcessId }" }
) } | ConvertTo-Json -Depth 5 | Set-Content "$Demo\services.json" -Encoding UTF8

$svc = "$Demo\svc.ps1"
$steps = [System.Collections.Generic.List[object]]::new()
function Invoke-Step([string]$shown, [scriptblock]$run) {
    $start = Get-Date
    $out = & $run 2>&1 | Out-String
    $steps.Add([ordered]@{ start = $start.ToString('o'); end = (Get-Date).ToString('o'); cmd = $shown; out = $out })
}
function Get-WorkerPid {
    $row = (pwsh -NoProfile -File $svc | Out-String) -split "`r?`n" | Where-Object { $_ -match '^worker\s+running' }
    if ($row -match 'running\s+(\d+)\s') { [int]$Matches[1] }
}

$tunnel = Start-Process pwsh -ArgumentList @('-NoProfile', '-File', "`"$tunnelScript`"") -WindowStyle Hidden -PassThru
$sup = Start-Process pwsh -ArgumentList @('-NoProfile', '-File', "`"$svc`"", 'supervise') -WindowStyle Hidden -PassThru
try {
    Start-Sleep -Seconds $SettleSeconds
    Invoke-Step 'svc' { pwsh -NoProfile -File $svc }
    $before = Get-WorkerPid
    if (-not $before) { throw 'The worker is not running.' }
    Invoke-Step "taskkill /F /T /PID $before" { taskkill.exe /F /T /PID $before }
    $killedAt = Get-Date
    $deadline = $killedAt.AddSeconds(60)
    do { Start-Sleep -Milliseconds 500; $after = Get-WorkerPid } while ((-not $after -or $after -eq $before) -and (Get-Date) -lt $deadline)
    if (-not $after -or $after -eq $before) { throw 'The supervisor did not restart the worker within 60 s.' }
    Invoke-Step 'svc' { pwsh -NoProfile -File $svc }
    Invoke-Step 'svc logs supervisor -n 2' { pwsh -NoProfile -File $svc logs supervisor -n 2 }
    $line = Get-Content "$Demo\logs\_supervisor.log" | Where-Object { $_ -match '\[worker\] restart' } | Select-Object -Last 1
    $restartedAt = [datetime]::ParseExact($line.Substring(0, 19), 'yyyy-MM-dd HH:mm:ss', $null)
    [ordered]@{
        prompt = "PS $Demo>"
        restartSeconds = [math]::Max(1, [int][math]::Round(($restartedAt - $killedAt).TotalSeconds))
        steps = $steps
    } | ConvertTo-Json -Depth 5 | Set-Content (Join-Path $here 'session.json') -Encoding UTF8
    foreach ($s in $steps) { "> $($s.cmd)"; $s.out }
}
finally {
    Stop-Process -Id $sup.Id -Force -ErrorAction SilentlyContinue
    Stop-Process -Id $tunnel.Id -Force -ErrorAction SilentlyContinue
    pwsh -NoProfile -File $svc stop all | Out-Null
    Start-Sleep -Seconds 1
    Remove-Item $Demo -Recurse -Force -ErrorAction SilentlyContinue
    if ($createdParent) { Remove-Item (Split-Path $Demo -Parent) -ErrorAction SilentlyContinue }
}
