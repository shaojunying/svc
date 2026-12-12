<p align="center">
  <img src="docs/banner.svg" alt="svc：在 Windows 上让本机的后台服务一直运行。不弹控制台窗口，不需要管理员权限，不注册 Windows 服务。" width="100%">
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
  <a href="README.md">English</a> · <b>中文</b>
</p>

---

**svc 让 Windows 本机上的小型后台服务一直运行，例如 API 网关、bot、开发服务器和监视脚本。** 它只有一个 PowerShell 脚本和一个 JSON 文件。svc 在后台启动每个服务。服务崩溃后，svc 重新启动它。一张表列出全部服务的状态。svc 不需要管理员权限，也不注册 Windows 服务。

```powershell
svc                     # 查看全部服务的状态
svc logs web -f         # 跟踪一个服务的日志
svc restart worker
```

## ✨ 为什么做

| | 不需要管理员权限 | 在你的桌面会话里运行 | 不弹控制台窗口或 Terminal 标签页 | 崩溃后重启 | 每个服务一个日志文件 |
|---|:---:|:---:|:---:|:---:|:---:|
| 启动文件夹里的快捷方式 | ✅ | ✅ | ❌ | ❌ | ❌ |
| 每个程序建一个计划任务 | ✅ | ✅ | ⚠️ | ⚠️ | ❌ |
| Windows 服务包装器（NSSM、WinSW） | ❌ | ❌ | ✅ | ✅ | ✅ |
| **svc** | ✅ | ✅ | ✅ | ✅ | ✅ |

- 🙈 **不弹窗口。** 每个服务都在 `conhost.exe --headless` 下运行。服务和它的子进程都不打开控制台窗口，也不打开 Windows Terminal 标签页。默认终端是 Windows Terminal 时，普通的计划任务会打开一个 Terminal 标签页，加 `-WindowStyle Hidden` 也一样。
- 👤 **以你的身份运行。** 登录时，一个计划任务在你的桌面会话里启动 supervisor。服务使用你的用户目录、环境变量和登录状态。需要交互式登录的工具因此能正常工作。Windows 服务则运行在 session 0。
- 🔁 **重启崩溃的服务。** supervisor 每 15 秒检查一次。重试间隔从 15 秒逐次翻倍，上限 10 分钟。
- ✋ **尊重手动停止。** 运行 `svc stop` 后，supervisor 不再启动这个服务，直到你运行 `svc start`。
- 🚪 **先检查端口。** 端口被别的进程占用时，svc 不启动服务，并显示占用端口的进程。
- 🔭 **显示别的工具启动的服务。** 把这类服务配置成 `external`，一条 `svc` 命令就能显示全部服务的状态。
- 📦 **只有一个文件。** 只需要 `svc.ps1` 和你的 `services.json`。svc 只注册一个计划任务。

## 🎬 演示

<p align="center">
  <img src="docs/demo.png" alt="svc 显示 5 个演示服务：web、api、worker 在运行，一次性的 warmup 已完成，外部的 tunnel 在运行。taskkill 结束了 worker。7 秒后，svc 显示 worker 又在运行，PID 变了，运行时间是 0m。supervisor 日志显示，它在崩溃 5 秒后重启了 worker。" width="100%">
</p>

<sub>这是一次真实运行，由 <code>docs/demo/record.ps1</code> 录制。上面的 banner 是示意图。</sub>

## 🚀 安装

需要 PowerShell 7（`pwsh`）。svc 在 Windows 11 上测试过。

```powershell
git clone https://github.com/shaojunying/svc.git
cd svc
Copy-Item services.example.json services.json   # 然后编辑 services.json
.\svc.cmd install                               # 注册登录时运行的计划任务 "svc supervisor"
Start-ScheduledTask -TaskName 'svc supervisor'  # 或者注销后重新登录
```

把这个文件夹加进 `PATH`，就能在任何目录运行 `svc`。`svc.cmd` 调用同目录下的 `svc.ps1`。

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

| 字段 | 作用 |
|:--|:--|
| `name` | 唯一的名字。命令和日志文件名都用它。 |
| `command` | 命令行，由 `cmd.exe` 运行。 |
| `cwd` | 工作目录。默认是你的用户目录。 |
| `env` | 额外的环境变量。 |
| `port` | 127.0.0.1 上的 TCP 端口。端口被占用时，svc 不启动服务。没有 `health` 时，端口能连通就算健康。 |
| `health` | 必须返回 200 的 URL。 |
| `autostart` | 登录时，supervisor 启动这个服务。 |
| `restart` | 服务退出后，supervisor 重新启动它。需要同时设置 `autostart`。 |
| `oneshot` | 命令只运行一次就退出。状态显示 `done`。 |
| `external` | 服务由别的工具启动。svc 只显示状态和日志。`start` 和 `stop` 是 PowerShell 命令，由 `svc start` 和 `svc stop` 运行。 |
| `match` | 用于没有端口和健康检查 URL 的 `external` 服务：匹配进程命令行的正则。 |
| `logs` | 用于 `external` 服务：`svc logs` 显示的日志文件。 |
| `description` | 说明文字。 |

[`services.example.json`](services.example.json) 里每种服务各有一个示例。`services.json` 可以随时修改。每条命令和 supervisor 的每次检查都会重新读取它。

## 🧰 命令

| 命令 | 作用 |
|:--|:--|
| `svc` | 显示全部服务和 supervisor 的状态。 |
| `svc start <name\|all>` | 在后台启动服务。输出写入 `logs\<name>.log`。 |
| `svc stop <name\|all>` | 停止服务的进程树。supervisor 不再重启它。 |
| `svc restart <name\|all>` | 先停止，再启动。 |
| `svc logs <name> [-f] [-n 200]` | 显示日志的末尾。`-f` 持续跟踪。`svc logs supervisor` 显示 supervisor 的日志。 |
| `svc open <name>` | 打开日志文件。 |
| `svc install` / `svc uninstall` | 注册或删除登录时运行的计划任务 `svc supervisor`。 |
| `svc supervisor-restart` | 重启 supervisor。修改 `svc.ps1` 后运行这条命令。 |
| `svc supervise` | 在前台运行 supervisor 循环。计划任务运行的就是这条命令。 |

`all` 指全部非 `external` 的服务。有服务没能启动时，`start` 和 `restart` 的退出码是 1。

## 🧩 工作原理

```mermaid
flowchart LR
    T["登录时的计划任务<br/>svc supervisor"] --> S["svc.ps1 supervise<br/>每 15 秒检查一次"]
    S -- "conhost --headless" --> C["cmd.exe<br/>title svc:name"]
    U["svc start / stop / status"] -- "conhost --headless" --> C
    C --> P["你的命令"]
    P -- "stdout + stderr" --> L[("logs/name.log")]
    U -. "按 title svc:name 找到它" .-> C
```

每个服务是一个 `cmd.exe`，它的命令行以 `title svc:<name> &` 开头。svc 按这个标记找服务，所以服务不需要 PID 文件。supervisor 重启后，能找到已经在运行的服务，不会重复启动。

`svc stop` 写入 `state\<name>.stopped`。有这个标记的服务，supervisor 跳过。supervisor 启动时（登录时），删除全部标记，再启动所有 `autostart` 服务。

每个文件夹只运行一个 supervisor。svc 用一个按文件夹路径命名的 mutex 保证这一点。supervisor 把自己的 PID 写入 `state\supervisor.pid`，`svc` 按这个文件显示 supervisor 的状态。

## 🛡️ 限制

- svc 在登录时启动，不在开机时启动。登录之前，服务都不运行。这是以你的身份运行的代价。
- svc 只在服务启动时轮转日志：大于 20 MB 的日志改名为 `<name>.log.1`。服务连续运行几周、输出又多时，日志会超过 20 MB。
- `command` 和 `env` 由 `cmd.exe` 解析。`cmd.exe` 在 `env` 生效之前展开 `%NAME%`。`env` 的值含 `"` 时，命令行会出错。
- svc 依赖 `conhost.exe --headless`。Windows 的伪控制台用这个参数，但微软没有为直接调用写文档。
- 只支持 Windows。

<details>
<summary><b>🧪 开发</b></summary>

`pwsh test\smoke.ps1` 把 `svc.ps1` 复制到临时目录，用假服务运行它。测试覆盖全部命令、端口检查、`external` 服务和 `oneshot` 服务。测试也覆盖 supervisor：崩溃后重启、尊重手动停止、每个文件夹只有一个 supervisor。测试不改计划任务，也不碰你自己的服务。整个测试约 2 分钟。退出码是失败的检查项数。

`docs/demo/record.ps1` 在 `C:\tools\svc` 运行演示，记录每条命令和它的输出。录制需要 8000 和 8080 端口，约 3 分钟。然后运行 `python docs/demo/render.py`，按录制结果生成 `docs/demo.png`。渲染需要 Pillow。

</details>

## 📄 许可证

[MIT](LICENSE)
