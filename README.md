# DeepSeek Harness 桌面启动器

一键在后台启动 [DeepSeek Harness](https://github.com/deepseek-ai) Web GUI（默认 `http://127.0.0.1:3080`），就绪后自动用 **Google Chrome** 打开（找不到 Chrome 时回退系统默认浏览器）。双击即用，无窗口闪烁；已运行时不会重复启动。

## 文件说明

| 文件 | 作用 |
| --- | --- |
| `start-dsh.ps1` | 启动主逻辑（检测已运行 → 引擎版本检查并**询问是否更新** → 隐藏后台启动 → 等待就绪 → 打开浏览器） |
| `restart-dsh.ps1` | 分离式重启助手（杀旧实例 → 按“原版本”引擎启动新实例 → 轮询就绪；**不弹窗、不静默升级**） |
| `restart-and-open.ps1` | 脱管“干净重启 + 打开带 token 浏览器”的一次性助手（供后台自动重启用） |
| `启动 DeepSeek Harness.vbs` | 零窗口闪烁的启动入口（调用同目录下的 `start-dsh.ps1`） |
| `README.md` | 本说明 |
| `engine.version` | 引擎“原版本”状态文件（记录最近一次实际使用的版本，供“不更新”时钉住该版本） |

## 引擎版本：更新前先询问

启动器启动的引擎是 `@deepseek-ai/dsh`（DeepSeek Harness 本体）。每次冷启动，
启动器会：

1. 用 `npm view @deepseek-ai/dsh version` 查询官方**最新版**（默认源失败自动回退
   npmmirror 镜像；`-SkipEngineCheck` 可跳过联网检查）。
2. 比较“原版本”（本机 PATH 上的 `dsh`，否则 `engine.version` 记录的版本）与最新版：
   - **没有新版本 / 无法联网** → 直接用原版本启动，不弹窗；
   - **发现新版本** → **弹窗询问**：“发现新版本 X，是否更新？”。
     - 选**「是」** → 用 `npx -y @deepseek-ai/dsh@X web` 启动最新版，并写入 `engine.version`；
     - 选**「否」** → 用**原版本**启动（本机 `dsh` 直接运行；本机没有则用
       `npx` 钉住 `engine.version` 里的版本，命中缓存、不会悄悄升级）。
3. 离线 / 无法连接 registry → 不中断启动，用原版本，并把原因写入日志。

`restart-dsh.ps1` / `restart-and-open.ps1` 运行在后台，**不会弹窗、也不会静默升级**，
重启时始终使用原版本（更新只能通过冷启动时的确认对话框进行）。

调试 / 自动化参数：

```powershell
# 只打印本次将使用的引擎与启动命令，不真正启动、不弹窗
powershell -ExecutionPolicy Bypass -File .\start-dsh.ps1 -DryRun
# 发现新版时直接更新（跳过询问）
powershell -ExecutionPolicy Bypass -File .\start-dsh.ps1 -UpdateMode yes
# 发现新版时一律不更新（跳过询问）
powershell -ExecutionPolicy Bypass -File .\start-dsh.ps1 -UpdateMode no
```

版本决策（含每次询问结果）追加记录到 `%USERPROFILE%\.dsh\launcher-logs\launcher.log`。

## 重启脚本（restart-dsh.ps1）

当 Web GUI 的插件（如 dshmarket）需要重新编译进 profile 时才生效时，需要重启服务进程。
`restart-dsh.ps1` 以**分离进程**方式完成重启，即使调用它的会话随旧进程一起中断，重启也会自动完成：

```powershell
# 分离后台启动（30 秒后杀旧实例并启动新实例）
Start-Process powershell.exe -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-File','"<本脚本完整路径>"','-ReallyRun') -WindowStyle Hidden

# 参数
#   -ReallyRun   必须显式传入才会真正执行；否则只写一条 dry-run 记录后退出
#   -Port        目标端口，默认 3080
#   -DelaySec    杀进程前的等待秒数，默认 30（留出消息投递窗口）
#   -StatusPath  状态文件路径，默认写到脚本同目录 restart-status.txt
```

要点：

- 通过 `netstat` 解析定位端口监听者（`Get-NetTCPConnection` 在部分沙箱环境下返回空），
  用 `taskkill /PID <pid> /T /F` 连子进程一起结束，并带竞态兜底重查。
- `node` 与 `dsh` 的入口均从 PATH 动态解析（与 `start-dsh.ps1` 相同逻辑），
  找不到 `dsh` 时自动回退 `npx -y @deepseek-ai/dsh web`，**不包含任何机器或个人路径**。
- 日志重定向到 `%USERPROFILE%\.dsh\launcher-logs\`，与启动器共用。

## 使用

- 双击 `启动 DeepSeek Harness.vbs`（或指向它的桌面快捷方式）即可。
- 已经有一个实例在运行时，再次双击只会打开浏览器，不会重复启动。
- 停止服务：在任务管理器里结束对应的 `node.exe` 进程。

## 在新机器上部署

1. **前置条件**：安装 [Node.js](https://nodejs.org/)（≥ 20）；`dsh` 命令在 PATH 中
   （通过 `npm i -g @deepseek-ai/dsh` 安装即可），或者机器上能用 `npx`。
2. **复制**：把本文件夹（三个文件）复制到目标机器任意位置，`start-dsh.ps1` 和
   `启动 DeepSeek Harness.vbs` 必须保持在**同一文件夹**内。
3. **可选**：为方便双击，创建桌面快捷方式：
   - 目标：`wscript.exe`
   - 参数：`"<复制到的路径>\启动 DeepSeek Harness.vbs"`
   - 图标可随意更换：右键快捷方式 → 属性 → 更改图标。

## 命令行方式

在本文件夹内运行：

```powershell
powershell -ExecutionPolicy Bypass -File .\start-dsh.ps1
```

## 工作原理

1. 用 TCP 直连探测 `127.0.0.1:3080`：已有监听 → 直接打开浏览器，退出。
2. 没有则通过 `node <@deepseek-ai/dsh 包>/lib/bin.js web --port 3080 --no-open` 以隐藏窗口
   在后台启动（从 PATH 中的 `dsh` 解析出真实入口，不依赖 npx 缓存里的版本化路径；
   找不到 `dsh` 时自动回退 `npx -y @deepseek-ai/dsh web --no-open`；
   `--no-open` 让服务端不再自己开默认浏览器，浏览器只由本启动器打开一次）。
3. 轮询等待端口就绪（最多 120 秒）→ 自动用 **Google Chrome** 打开
   （找不到 Chrome 时回退系统默认浏览器）。
4. 超时 → 弹出提示窗口并给出日志位置。

## 访问鉴权（token）说明

新版 `dsh web` 每次启动会生成**随机访问 token**，完整访问地址形如
`http://127.0.0.1:3080/?token=…`（服务启动时打印在 `web.stdout.log`）；首次用该地址
打开后浏览器会种下 cookie，之后裸地址 `http://127.0.0.1:3080` 也能进。

- 启动器现在会**解析 `web.stdout.log` 里打印的带 token 地址**再打开浏览器
  （找不到时才退回裸地址并记入 `launcher.log`），因此**由本启动器启动/重启的实例
  不会再出现 “authentication required”**。
- 若浏览器仍提示 `dsh web authentication required`：说明当前 3080 上的实例不是由本
  启动器启动的（例如从其它终端手工启动），其 token 不在日志里。请打开启动该实例的
  终端里 `dsh web: http://127.0.0.1:3080/?token=…` 那行完整地址一次（种下 cookie）；
  或重启一次服务（见下文 `restart-dsh.ps1` / 杀掉 `node.exe` 后再双击启动器）。

## 日志

启动过程输出保存在：

- `%USERPROFILE%\.dsh\launcher-logs\web.stdout.log`
- `%USERPROFILE%\.dsh\launcher-logs\web.stderr.log`
- `%USERPROFILE%\.dsh\launcher-logs\launcher.log`（启动器的引擎版本决策，追加写）

`web.*.log` 为服务进程输出，每次启动覆盖；`launcher.log` 由启动器自身追加。

## 注意事项

- 启动器依赖 `dsh` 在 PATH 中，或 Node.js 的 `npx` 可用；首次冷启动若需安装依赖
  可能超过 120 秒，超时后请查看日志确认进度。
- 数据目录默认是 `%USERPROFILE%\.dsh`（可用环境变量 `DSH_HOME` 覆盖）。
