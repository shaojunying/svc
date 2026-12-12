# Smoke test: runs a copy of svc.ps1 from a temp folder against fake services.
# Checks start, status, health, logs, stop, restart, the port check, external
# services, a oneshot service and the supervisor (restart after a crash, manual
# stop respected, one supervisor per folder).
# It does not touch the scheduled task or any service outside the temp folder.
# Takes about a minute. Exit code = number of failed checks.
$ErrorActionPreference = 'Stop'
$repo = Split-Path $PSScriptRoot -Parent
$tmp = Join-Path ([IO.Path]::GetTempPath()) ('svc-smoke-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory $tmp | Out-Null
Copy-Item (Join-Path $repo 'svc.ps1') $tmp
$svc = Join-Path $tmp 'svc.ps1'
$id = [guid]::NewGuid().ToString('N').Substring(0, 6)
$script:fails = 0
$supervisor = $null
$busy = $null

function Get-FreePort {
    $l = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 0); $l.Start()
    $p = $l.LocalEndpoint.Port; $l.Stop(); $p
}

function Invoke-Svc {
    $out = & pwsh -NoProfile -File $svc @args 2>&1 | Out-String
    [pscustomobject]@{ Code = $LASTEXITCODE; Out = $out }
}

function Get-Row([string]$name) {
    $lines = (Invoke-Svc).Out -split "`r?`n"
    $lines | Where-Object { $_ -match ('^\s*' + [regex]::Escape($name) + '\s') } | Select-Object -First 1
}

function Get-RowPid([string]$name) {
    $r = Get-Row $name
    if ($r -match '\s(\d{2,})\s+\d+[mhd]') { [int]$Matches[1] }
}

function Wait-Until([scriptblock]$cond, [int]$sec) {
    $end = (Get-Date).AddSeconds($sec)
    while ((Get-Date) -lt $end) { if (& $cond) { return $true }; Start-Sleep -Milliseconds 500 }
    return [bool](& $cond)
}

function Check([string]$what, [bool]$ok, [string]$detail = '') {
    if ($ok) { Write-Host "PASS  $what" -ForegroundColor Green }
    else { Write-Host "FAIL  $what" -ForegroundColor Red; if ($detail) { Write-Host ($detail.TrimEnd() -replace '(?m)^', '      ') }; $script:fails++ }
}

try {
    $httpPort = Get-FreePort
    $busyPort = Get-FreePort
    $busy = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, $busyPort); $busy.Start()
    $http = "smk$id-http"; $tick = "smk$id-tick"; $once = "smk$id-once"; $blocked = "smk$id-busy"
    $extHealth = "smk$id-ext-health"; $extMatch = "smk$id-ext-match"

    # --- commands without a config
    $r = Invoke-Svc help
    Check 'help prints the usage' ($r.Code -eq 0 -and $r.Out -match 'svc start') $r.Out
    $r = Invoke-Svc no-such-command
    Check 'an unknown command exits 2' ($r.Code -eq 2) $r.Out
    $r = Invoke-Svc
    Check 'a missing services.json is reported' ($r.Code -ne 0 -and $r.Out -match 'services\.example\.json') $r.Out

    $fakeHttp = Join-Path $repo 'test\fake-http.ps1'
    $config = @{ services = @(
        @{ name = $http; command = "pwsh -NoProfile -File `"$fakeHttp`" -Port $httpPort"; env = @{ SMOKE_VAR = 'hello' }
           port = $httpPort; health = "http://127.0.0.1:$httpPort/"; autostart = $true; restart = $true }
        @{ name = $tick; command = 'ping -t 127.0.0.1'; autostart = $true; restart = $true }
        @{ name = $once; command = 'echo once-done'; oneshot = $true; autostart = $false }
        @{ name = $blocked; command = 'ping -t 127.0.0.1'; port = $busyPort }
        @{ name = $extHealth; external = $true; health = "http://127.0.0.1:$httpPort/"; port = $httpPort; start = 'exit 0'; stop = 'exit 0' }
        @{ name = $extMatch; external = $true; match = "fake-http\.ps1.*$httpPort"; start = 'exit 0'; stop = 'exit 0' }
    ) }
    $config | ConvertTo-Json -Depth 5 | Set-Content (Join-Path $tmp 'services.json') -Encoding UTF8

    # --- start, status, health, env, external services
    Check 'status shows a service as stopped before start' ((Get-Row $http) -match 'stopped') (Get-Row $http)
    $r = Invoke-Svc start $http
    Check 'start exits 0' ($r.Code -eq 0) $r.Out
    Check 'the service is running and healthy' (Wait-Until { (Get-Row $http) -match 'running\s+ok' } 15) (Get-Row $http)
    $log = Get-Content (Join-Path $tmp "logs\$http.log") -Raw
    Check 'env values reach the service' ($log -match 'SMOKE_VAR=hello') $log
    Check 'an external service is found by its health URL' ((Get-Row $extHealth) -match 'up \(external\)') (Get-Row $extHealth)
    Check 'an external service is found by its command line' ((Get-Row $extMatch) -match 'up \(external\)') (Get-Row $extMatch)

    # --- logs, port check, unknown name, oneshot
    $r = Invoke-Svc start $tick
    Check 'a service without a port starts' ($r.Code -eq 0 -and ((Get-Row $tick) -match 'running')) $r.Out
    $r = Invoke-Svc logs $tick -n 5
    Check 'logs shows the service output' ($r.Code -eq 0 -and $r.Out -match [regex]::Escape("$tick.log")) $r.Out
    $r = Invoke-Svc start $blocked
    Check 'a busy port blocks the start and exits 1' ($r.Code -eq 1 -and $r.Out -match 'in use') $r.Out
    $r = Invoke-Svc start "smk$id-nope"
    Check 'an unknown service name fails' ($r.Code -ne 0 -and $r.Out -match 'No service named') $r.Out
    $r = Invoke-Svc start $once
    Check 'a oneshot service runs' ($r.Code -eq 0) $r.Out
    Check 'a finished oneshot service shows as done' (Wait-Until { (Get-Row $once) -match '\bdone\b' } 10) (Get-Row $once)

    # --- stop and restart
    $r = Invoke-Svc stop $tick
    Check 'stop marks the service as stopped by hand' ($r.Code -eq 0 -and ((Get-Row $tick) -match 'stopped \(manual\)')) "$($r.Out)`n$(Get-Row $tick)"
    $pid1 = Get-RowPid $http
    $r = Invoke-Svc restart $http
    $pid2 = Get-RowPid $http
    Check 'restart gives a new process' ($r.Code -eq 0 -and $pid1 -and $pid2 -and $pid1 -ne $pid2) "pid $pid1 -> $pid2`n$($r.Out)"

    # --- supervisor
    $supervisor = Start-Process pwsh -ArgumentList @('-NoProfile', '-File', "`"$svc`"", 'supervise') -WindowStyle Hidden -PassThru
    Check 'status sees the supervisor' (Wait-Until { (Invoke-Svc).Out -match 'supervisor: running' } 10) (Invoke-Svc).Out
    Check 'the supervisor starts autostart services at boot' (Wait-Until { (Get-Row $tick) -match 'running' } 15) (Get-Row $tick)
    $r = Invoke-Svc stop $tick
    $second = Start-Process pwsh -ArgumentList @('-NoProfile', '-File', "`"$svc`"", 'supervise') -WindowStyle Hidden -PassThru
    Check 'a second supervisor for the same folder exits at once' ($second.WaitForExit(15000))
    $pidBefore = Get-RowPid $http
    & taskkill.exe /PID $pidBefore /T /F *> $null
    Check 'the supervisor restarts a crashed service' (Wait-Until { $p = Get-RowPid $http; $p -and $p -ne $pidBefore } 40) (Get-Row $http)
    Check 'the restarted service is healthy' (Wait-Until { (Get-Row $http) -match 'running\s+ok' } 15) (Get-Row $http)
    Check 'the supervisor leaves a manually stopped service alone' ((Get-Row $tick) -match 'stopped \(manual\)') (Get-Row $tick)
    $supLog = Get-Content (Join-Path $tmp 'logs\_supervisor.log') -Raw
    Check 'the supervisor logs the restart' ($supLog -match [regex]::Escape("[$http] restart (attempt 1)")) $supLog
}
finally {
    if ($supervisor -and -not $supervisor.HasExited) { Stop-Process -Id $supervisor.Id -Force -ErrorAction SilentlyContinue }
    if (Test-Path (Join-Path $tmp 'services.json')) { Invoke-Svc stop all | Out-Null }
    if ($busy) { $busy.Stop() }
    Start-Sleep -Seconds 1
    Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host ''
if ($script:fails) { Write-Host "$($script:fails) check(s) failed." -ForegroundColor Red } else { Write-Host 'All checks passed.' -ForegroundColor Green }
exit $script:fails
