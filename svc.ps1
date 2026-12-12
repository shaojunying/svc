# svc: keep local background services running on Windows.
# No console windows, no admin rights, no Windows services.
# Config: services.json next to this script. Logs: logs\<name>.log.
param(
    [Parameter(Position = 0)][string]$Cmd = 'status',
    [Parameter(Position = 1)][string]$Name,
    [Alias('f')][switch]$Follow,
    [Alias('n')][int]$Lines = 100
)

$Usage = @'
svc                      status of all services
svc start   <name|all>   start (hidden, output appended to logs\<name>.log)
svc stop    <name|all>   stop the process tree; the supervisor will not restart it
svc restart <name|all>
svc logs    <name> [-f] [-n 200]   show the log; -f follows it
svc open    <name>       open the log file
svc supervise            run the supervisor loop (the logon task runs this)
svc install | uninstall  register / remove the logon task "svc supervisor"
svc supervisor-restart   restart the supervisor (reloads svc.ps1)
'@

$ErrorActionPreference = 'Stop'
$Root      = $PSScriptRoot
$Config    = Join-Path $Root 'services.json'
$LogDir    = Join-Path $Root 'logs'
$StateDir  = Join-Path $Root 'state'
$SupLog    = Join-Path $LogDir '_supervisor.log'
$SupPidFile = Join-Path $StateDir 'supervisor.pid'
$TaskName  = 'svc supervisor'
$MaxLogMB  = 20
New-Item -ItemType Directory -Force $LogDir, $StateDir | Out-Null

function Get-Services {
    if (-not (Test-Path $Config)) { throw "$Config not found. Copy services.example.json to services.json and edit it." }
    (Get-Content $Config -Raw -Encoding UTF8 | ConvertFrom-Json).services
}

function Get-Service1([string]$n) {
    $s = Get-Services | Where-Object name -eq $n
    if (-not $s) { throw "No service named '$n'. Services: $((Get-Services).name -join ', ')" }
    $s
}

function Select-Targets([string]$n) {
    if (-not $n) { throw 'Missing service name.' }
    if ($n -eq 'all') { Get-Services | Where-Object { -not $_.external } } else { Get-Service1 $n }
}

function Get-LogPath($s) { Join-Path $LogDir "$($s.name).log" }

function Write-SupLog([string]$m) {
    Add-Content -LiteralPath $SupLog -Value ('{0:yyyy-MM-dd HH:mm:ss} {1}' -f (Get-Date), $m) -Encoding UTF8
}

function Test-Port([int]$p) {
    $c = New-Object System.Net.Sockets.TcpClient
    try { $c.ConnectAsync('127.0.0.1', $p).Wait(500) -and $c.Connected } catch { $false } finally { $c.Dispose() }
}

function Get-PortOwner([int]$p) {
    $c = Get-NetTCPConnection -LocalPort $p -State Listen -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($c) { Get-Process -Id $c.OwningProcess -ErrorAction SilentlyContinue }
}

# The managed process is the cmd.exe whose command line starts with "title svc:<name> &".
function Get-SvcProc($s, $all = $null) {
    if (-not $all) { $all = Get-CimInstance Win32_Process -Filter "Name='cmd.exe'" }
    $pat = 'title svc:' + [regex]::Escape($s.name) + ' &'
    $all | Where-Object { $_.CommandLine -match $pat } | Select-Object -First 1
}

# The supervisor of this folder writes its PID to state\supervisor.pid.
function Get-Supervisor {
    if (-not (Test-Path $SupPidFile)) { return }
    $id = 0
    if (-not [int]::TryParse((Get-Content $SupPidFile -Raw).Trim(), [ref]$id)) { return }
    Get-CimInstance Win32_Process -Filter "ProcessId=$id" | Where-Object { $_.CommandLine -match '\ssupervise\b' }
}

function Test-Health($s) {
    if ($s.health) {
        try { $r = Invoke-WebRequest -Uri $s.health -UseBasicParsing -TimeoutSec 3; return ($r.StatusCode -eq 200) } catch { return $false }
    }
    if ($s.port) { return (Test-Port $s.port) }
    return $null
}

function Start-Svc($s) {
    if ($s.external) {
        Write-Host "[$($s.name)] managed elsewhere, running: $($s.start)"
        pwsh -NoProfile -Command $s.start | Out-Host
        return
    }
    Remove-Item (Join-Path $StateDir "$($s.name).stopped") -ErrorAction SilentlyContinue
    if (Get-SvcProc $s) { Write-Host "[$($s.name)] already running."; return $true }
    if ($s.port -and (Test-Port $s.port)) {
        $o = Get-PortOwner $s.port
        Write-Host "[$($s.name)] port $($s.port) is in use by $($o.ProcessName) (pid $($o.Id)); not starting." -ForegroundColor Yellow
        return $false
    }
    $log = Get-LogPath $s
    if ((Test-Path $log) -and ((Get-Item $log).Length -gt $MaxLogMB * 1MB)) { Move-Item $log "$log.1" -Force }
    Add-Content -LiteralPath $log -Value ("`r`n===== [svc] start {0:yyyy-MM-dd HH:mm:ss} : {1}" -f (Get-Date), $s.command) -Encoding UTF8

    $parts = @("title svc:$($s.name) ", 'chcp 65001>nul')
    if ($s.env) { foreach ($p in $s.env.PSObject.Properties) { $parts += "set `"$($p.Name)=$($p.Value)`"" } }
    $cwd = if ($s.cwd) { $s.cwd } else { $env:USERPROFILE }
    $parts += "cd /d `"$cwd`""
    $parts += "$($s.command) >> `"$log`" 2>&1"
    $inner = $parts -join '& '
    # conhost --headless: no console window and no Windows Terminal tab, for this process and its children.
    Start-Process -FilePath "$env:SystemRoot\System32\conhost.exe" -ArgumentList "--headless cmd.exe /d /s /c `"$inner`"" -WindowStyle Hidden | Out-Null
    Start-Sleep -Milliseconds 800
    if (Get-SvcProc $s) { Write-Host "[$($s.name)] started. Log: $log" -ForegroundColor Green; return $true }
    if ($s.oneshot) { Write-Host "[$($s.name)] ran (oneshot). Log: $log"; return $true }
    Write-Host "[$($s.name)] exited right after start. See: svc logs $($s.name)" -ForegroundColor Red
    return $false
}

function Stop-Svc($s, [switch]$NoFlag) {
    if ($s.external) {
        Write-Host "[$($s.name)] managed elsewhere, running: $($s.stop)"
        pwsh -NoProfile -Command $s.stop | Out-Host
        return
    }
    if (-not $NoFlag) { New-Item -ItemType File -Force (Join-Path $StateDir "$($s.name).stopped") | Out-Null }
    $p = Get-SvcProc $s
    if (-not $p) { Write-Host "[$($s.name)] not running."; return }
    & taskkill.exe /PID $p.ProcessId /T /F *> $null
    $parent = Get-Process -Id $p.ParentProcessId -ErrorAction SilentlyContinue
    if ($parent -and $parent.ProcessName -eq 'conhost') { Stop-Process -Id $parent.Id -Force -ErrorAction SilentlyContinue }
    Add-Content -LiteralPath (Get-LogPath $s) -Value ("===== [svc] stop {0:yyyy-MM-dd HH:mm:ss}" -f (Get-Date)) -Encoding UTF8
    Write-Host "[$($s.name)] stopped (pid $($p.ProcessId))."
}

function Format-Uptime([datetime]$t) {
    $d = (Get-Date) - $t
    if ($d.TotalDays -ge 1) { '{0}d{1}h' -f [int][math]::Floor($d.TotalDays), $d.Hours }
    elseif ($d.TotalHours -ge 1) { '{0}h{1}m' -f [int][math]::Floor($d.TotalHours), $d.Minutes }
    else { '{0}m' -f [int][math]::Floor($d.TotalMinutes) }
}

function Show-Status {
    $all = Get-CimInstance Win32_Process -Filter "Name='cmd.exe'"
    $rows = foreach ($s in Get-Services) {
        $state = 'stopped'; $procId = ''; $up = ''; $health = ''
        if ($s.external) {
            if ($s.match) {
                # No port or health URL: find the process by its command line.
                $mp = Get-CimInstance Win32_Process | Where-Object { $_.CommandLine -match $s.match -and $_.Name -ne 'conhost.exe' } | Select-Object -First 1
                $state = if ($mp) { 'up (external)' } else { 'down (external)' }
                if ($mp) { $procId = $mp.ProcessId; $up = Format-Uptime $mp.CreationDate }
            } else {
                $h = Test-Health $s
                $state = if ($h) { 'up (external)' } else { 'down (external)' }
                if ($s.port -and ($o = Get-PortOwner $s.port)) { $procId = $o.Id; $up = Format-Uptime $o.StartTime }
            }
        } else {
            $p = Get-SvcProc $s $all
            if ($p) {
                $state = 'running'; $procId = $p.ProcessId; $up = Format-Uptime $p.CreationDate
                $h = Test-Health $s
                $health = if ($null -eq $h) { '' } elseif ($h) { 'ok' } else { 'FAIL' }
            } elseif ($s.oneshot -and (Test-Path (Get-LogPath $s))) {
                $state = 'done'
            } elseif ($s.port -and (Test-Port $s.port)) {
                $o = Get-PortOwner $s.port
                $state = "port busy: $($o.ProcessName) $($o.Id)"
            } elseif (Test-Path (Join-Path $StateDir "$($s.name).stopped")) {
                $state = 'stopped (manual)'
            }
        }
        [pscustomobject]@{
            NAME = $s.name; STATE = $state; HEALTH = $health; PORT = $s.port; PID = $procId; UPTIME = $up
            AUTO = if ($s.external) { 'ext' } elseif ($s.autostart) { 'yes' } else { 'no' }
        }
    }
    $rows | Format-Table -AutoSize | Out-String -Width 200 | Write-Host
    $sup = Get-Supervisor | Select-Object -First 1
    if ($sup) { Write-Host "supervisor: running (pid $($sup.ProcessId), up $(Format-Uptime $sup.CreationDate)). Log: svc logs supervisor" }
    else { Write-Host "supervisor: NOT running. Start it: Start-ScheduledTask -TaskName '$TaskName'" -ForegroundColor Yellow }
}

function Show-Logs([string]$n) {
    if (-not $n) { throw 'Missing service name.' }
    if ($n -eq 'supervisor') { $files = @($SupLog) }
    else {
        $s = Get-Service1 $n
        $files = if ($s.external -and $s.logs) { @($s.logs) } else { @(Get-LogPath $s) }
    }
    $files = @($files | Where-Object { Test-Path $_ })
    if (-not $files) { Write-Host 'No log file yet.'; return }
    if ($Follow) {
        Write-Host "== $($files[0])  (Ctrl+C to quit)" -ForegroundColor Cyan
        Get-Content -LiteralPath $files[0] -Tail $Lines -Wait -Encoding UTF8
    } else {
        foreach ($f in $files) { Write-Host "== $f" -ForegroundColor Cyan; Get-Content -LiteralPath $f -Tail $Lines -Encoding UTF8 }
    }
}

function Invoke-Supervise {
    # One supervisor per copy of svc.ps1: the mutex name is derived from the script folder.
    $hash = [Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes($Root.ToLowerInvariant()))
    $mutexName = 'Local\svc-supervisor-' + [BitConverter]::ToString($hash, 0, 6).Replace('-', '')
    $mutex = [System.Threading.Mutex]::new($false, $mutexName)
    try { if (-not $mutex.WaitOne(0)) { Write-Host 'The supervisor is already running.'; return } } catch [System.Threading.AbandonedMutexException] {}
    Set-Content -LiteralPath $SupPidFile -Value $PID
    Write-SupLog "supervisor start (pid $PID)"
    Get-ChildItem $StateDir -Filter '*.stopped' -ErrorAction SilentlyContinue | Remove-Item -Force
    $backoff = @{}; $nextTry = @{}; $warned = @{}
    foreach ($s in Get-Services | Where-Object { $_.autostart -and -not $_.external }) {
        $out = Start-Svc $s 6>&1 | Where-Object { $_ -isnot [bool] } | Out-String
        Write-SupLog ("[{0}] boot: {1}" -f $s.name, $out.Trim())
    }
    while ($true) {
        Start-Sleep -Seconds 15
        try {
            $all = Get-CimInstance Win32_Process -Filter "Name='cmd.exe'"
            foreach ($s in Get-Services | Where-Object { $_.autostart -and $_.restart -and -not $_.oneshot -and -not $_.external }) {
                $n = $s.name
                if (Get-SvcProc $s $all) { if ($backoff[$n]) { $backoff[$n] = 0 }; $warned.Remove($n); continue }
                if (Test-Path (Join-Path $StateDir "$n.stopped")) { continue }
                if ($s.port -and (Test-Port $s.port)) {
                    if (-not $warned[$n]) { $o = Get-PortOwner $s.port; Write-SupLog "[$n] port $($s.port) used by $($o.ProcessName) $($o.Id); not starting"; $warned[$n] = $true }
                    continue
                }
                if ($nextTry[$n] -and (Get-Date) -lt $nextTry[$n]) { continue }
                $b = [int]$backoff[$n]
                $out = Start-Svc $s 6>&1 | Where-Object { $_ -isnot [bool] } | Out-String
                Write-SupLog ("[{0}] restart (attempt {1}): {2}" -f $n, ($b + 1), $out.Trim())
                $backoff[$n] = $b + 1
                $nextTry[$n] = (Get-Date).AddSeconds([math]::Min(600, 15 * [math]::Pow(2, $b)))
            }
        } catch { Write-SupLog "loop error: $($_.Exception.Message)" }
    }
}

function Install-Task {
    $pwsh = (Get-Command pwsh).Source
    $action = New-ScheduledTaskAction -Execute "$env:SystemRoot\System32\conhost.exe" `
        -Argument "--headless `"$pwsh`" -NoLogo -NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`" supervise"
    $trigger = New-ScheduledTaskTrigger -AtLogOn -User "$env:USERDOMAIN\$env:USERNAME"
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
        -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew -StartWhenAvailable
    Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger -Settings $settings `
        -Description "Start and watch the services in $Config" -Force | Out-Null
    Write-Host "Registered the scheduled task '$TaskName' (runs at logon)."
}

function Restart-Supervisor {
    Get-Supervisor | ForEach-Object { Stop-Process -Id $_.ProcessId -Force; Write-Host "Stopped the supervisor (pid $($_.ProcessId))." }
    # The task ignores a new start while its last run still shows as running.
    $deadline = (Get-Date).AddSeconds(15)
    while ((Get-ScheduledTask -TaskName $TaskName).State -eq 'Running' -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 300 }
    Start-ScheduledTask -TaskName $TaskName
    $deadline = (Get-Date).AddSeconds(15)
    while (-not (Get-Supervisor) -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 300 }
    $sup = Get-Supervisor | Select-Object -First 1
    if ($sup) { Write-Host "Started the supervisor again through the scheduled task (pid $($sup.ProcessId))." }
    else { Write-Host 'The supervisor did not start. See: svc logs supervisor' -ForegroundColor Red; exit 1 }
}

switch ($Cmd) {
    { $_ -in 'status', 'ls', 'list' } { Show-Status }
    'start'   { $ok = $true; foreach ($s in Select-Targets $Name) { if ((Start-Svc $s) -eq $false) { $ok = $false } }; if (-not $ok) { exit 1 } }
    'stop'    { foreach ($s in Select-Targets $Name) { Stop-Svc $s } }
    'restart' {
        $ok = $true
        foreach ($s in Select-Targets $Name) { Stop-Svc $s -NoFlag; Start-Sleep -Seconds 1; if ((Start-Svc $s) -eq $false) { $ok = $false } }
        if (-not $ok) { exit 1 }
    }
    'logs'    { Show-Logs $Name }
    'open'    { $s = Get-Service1 $Name; Invoke-Item (Get-LogPath $s) }
    'supervise' { Invoke-Supervise }
    'install'   { Install-Task }
    'uninstall' { Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false; Write-Host "Removed the scheduled task '$TaskName'." }
    'supervisor-restart' { Restart-Supervisor }
    { $_ -in 'help', '/?' } { Write-Host $Usage }
    default { Write-Host "Unknown command '$Cmd'.`n" -ForegroundColor Red; Write-Host $Usage; exit 2 }
}
