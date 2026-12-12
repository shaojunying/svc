<p align="center">
  <img src="docs/banner.svg" alt="svc: keep your local background services running on Windows. No console windows, no admin rights, no Windows services." width="100%">
</p>

<p align="center">
  <a href="LICENSE"><img alt="License: MIT" src="https://img.shields.io/github/license/shaojunying/svc?color=81c995"></a>
  <img alt="PowerShell 7+" src="https://img.shields.io/badge/PowerShell-7%2B-5391FE?logo=powershell&logoColor=white">
  <img alt="Windows" src="https://img.shields.io/badge/platform-Windows-0078D4">
  <img alt="Zero dependencies" src="https://img.shields.io/badge/dependencies-0-brightgreen">
  <img alt="No admin rights" src="https://img.shields.io/badge/admin%20rights-not%20needed-8ab4f8">
  <a href="https://github.com/shaojunying/svc/stargazers"><img alt="GitHub stars" src="https://img.shields.io/github/stars/shaojunying/svc?style=social"></a>
</p>

<p align="center">
  <b>English</b> · <a href="README.zh-CN.md">中文</a>
</p>

---

**svc keeps the small background services on your Windows machine running: API gateways, bots, dev servers, watchers.** It is one PowerShell script and one JSON file. svc starts each service hidden, restarts it when it crashes, and shows all of them in one table. It needs no admin rights and installs no Windows service.

```powershell
svc                     # status of all services
svc logs web -f         # follow a log
svc restart worker
```

## ✨ Why

| | No admin rights | Runs in your desktop session | No console window or Terminal tab | Restarts on crash | Log file per service |
|---|:---:|:---:|:---:|:---:|:---:|
| Shortcut in the Startup folder | ✅ | ✅ | ❌ | ❌ | ❌ |
| One scheduled task per program | ✅ | ✅ | ⚠️ | ⚠️ | ❌ |
| Windows service wrappers (NSSM, WinSW) | ❌ | ❌ | ✅ | ✅ | ✅ |
| **svc** | ✅ | ✅ | ✅ | ✅ | ✅ |

- 🙈 **No windows.** Each service runs under `conhost.exe --headless`. No console window and no Windows Terminal tab opens, for the service or for its child processes. A plain scheduled task opens a Terminal tab when Windows Terminal is the default terminal, even with `-WindowStyle Hidden`.
- 👤 **Runs as you.** A logon task starts the supervisor in your desktop session. Services get your profile, your environment and your sign-in, so tools that need your interactive login keep working. A Windows service runs in session 0 instead.
- 🔁 **Restarts crashed services.** The supervisor checks every 15 seconds. Retries back off from 15 seconds to 10 minutes.
- ✋ **Respects a manual stop.** After `svc stop`, the supervisor leaves the service down until `svc start`.
- 🚪 **Checks the port first.** svc does not start a service when another process holds its port, and it tells you which process.
- 🔭 **Shows services it does not own.** Add services that other tools start as `external`, and one `svc` command shows the status of everything.
- 📦 **One file.** `svc.ps1` and your `services.json`. The only thing it registers is one scheduled task.

## 🎬 Demo

<p align="center">
  <img src="docs/demo.png" alt="svc shows five demo services: web, api and worker running, a oneshot warmup done, and an external tunnel up. taskkill ends the worker. Seven seconds later, svc shows the worker running again with a new PID and an uptime of 0m. The supervisor log shows that it restarted the worker 5 seconds after the crash." width="100%">
</p>

<sub>A real run, recorded by <code>docs/demo/record.ps1</code>. The banner above is an illustration.</sub>

## 🚀 Install

You need PowerShell 7 (`pwsh`). svc is tested on Windows 11.

```powershell
git clone https://github.com/shaojunying/svc.git
cd svc
Copy-Item services.example.json services.json   # then edit services.json
.\svc.cmd install                               # registers the logon task "svc supervisor"
Start-ScheduledTask -TaskName 'svc supervisor'  # or sign out and in again
```

Add the folder to your `PATH` to type `svc` anywhere. `svc.cmd` calls the `svc.ps1` next to it.

## 🧾 services.json

```json
{
  "services": [
    {
      "name": "web",
      "command": "python -m http.server 8000 --bind 127.0.0.1",
      "cwd": "C:\\path\\to\\site",
      "env": { "PYTHONUNBUFFERED": "1" },
      "port": 8000,
      "health": "http://127.0.0.1:8000/",
      "autostart": true,
      "restart": true
    }
  ]
}
```

| Field | What it does |
|:--|:--|
| `name` | Unique name. Commands and the log file use it. |
| `command` | Command line. `cmd.exe` runs it. |
| `cwd` | Working folder. Default: your profile folder. |
| `env` | Extra environment variables. |
| `port` | TCP port on 127.0.0.1. svc does not start the service while the port is in use. Without `health`, an open port means healthy. |
| `health` | URL that must return 200. |
| `autostart` | The supervisor starts the service at logon. |
| `restart` | The supervisor restarts the service when it exits. Needs `autostart`. |
| `oneshot` | The command runs once and exits. Status shows `done`. |
| `external` | Another tool starts the service. svc shows its status and logs. `start` and `stop` are PowerShell commands that `svc start` and `svc stop` run. |
| `match` | For `external` services without a port or health URL: a regex for the command line of the process. |
| `logs` | For `external` services: the log files that `svc logs` shows. |
| `description` | Free text. |

[`services.example.json`](services.example.json) has one example of each kind. You can change `services.json` at any time. svc reads it again on each command and each supervisor check.

## 🧰 Commands

| Command | What it does |
|:--|:--|
| `svc` | Status of all services and of the supervisor. |
| `svc start <name\|all>` | Start hidden. Output goes to `logs\<name>.log`. |
| `svc stop <name\|all>` | Stop the process tree. The supervisor does not restart it. |
| `svc restart <name\|all>` | Stop, then start. |
| `svc logs <name> [-f] [-n 200]` | Show the end of the log. `-f` follows it. `svc logs supervisor` shows the supervisor log. |
| `svc open <name>` | Open the log file. |
| `svc install` / `svc uninstall` | Register or remove the logon task `svc supervisor`. |
| `svc supervisor-restart` | Restart the supervisor, for example after you change `svc.ps1`. |
| `svc supervise` | Run the supervisor loop in the foreground. The logon task runs this. |

`all` means all services that are not `external`. `start` and `restart` exit with 1 when a service does not start.

## 🧩 How it works

```mermaid
flowchart LR
    T["logon task<br/>svc supervisor"] --> S["svc.ps1 supervise<br/>checks every 15 s"]
    S -- "conhost --headless" --> C["cmd.exe<br/>title svc:name"]
    U["svc start / stop / status"] -- "conhost --headless" --> C
    C --> P["your command"]
    P -- "stdout + stderr" --> L[("logs/name.log")]
    U -. "finds it by title svc:name" .-> C
```

Each service is a `cmd.exe` whose command line starts with `title svc:<name> &`. svc finds a service by this marker, so it keeps no PID files for services. A restarted supervisor finds the services that are already running and does not start them twice.

`svc stop` writes `state\<name>.stopped`, and the supervisor skips a service with this mark. When the supervisor starts (at logon), it removes all marks and starts every `autostart` service.

Only one supervisor runs for each folder. A named mutex, derived from the folder path, enforces this. The supervisor writes its PID to `state\supervisor.pid`, and `svc` uses this file to show the supervisor status.

## 🛡️ Limits

- svc starts at logon, not at boot. Nothing runs before you sign in. This is the cost of running as you.
- svc rotates a log only when the service starts: a log larger than 20 MB becomes `<name>.log.1`. A service that runs for weeks and prints a lot can grow its log past 20 MB.
- `cmd.exe` reads `command` and `env`. It expands `%NAME%` before the `env` entries take effect. A `"` in an `env` value breaks the command line.
- svc relies on `conhost.exe --headless`. Windows uses this option for its pseudo console, but Microsoft does not document it for direct use.
- Windows only.

<details>
<summary><b>🧪 Development</b></summary>

`pwsh test\smoke.ps1` copies `svc.ps1` to a temp folder and runs it against fake services. It checks the commands, the port check, and `external` and `oneshot` services. It also checks the supervisor: restart after a crash, manual stop respected, one supervisor per folder. It does not touch the scheduled task or your own services. It takes about two minutes. The exit code is the number of failed checks.

`docs/demo/record.ps1` runs the demo in `C:\tools\svc` and records each command with its output. It needs ports 8000 and 8080 and takes about three minutes. `python docs/demo/render.py` then draws `docs/demo.png` from the recording. It needs Pillow.

</details>

## 📄 License

[MIT](LICENSE)
