# DeepSeek Harness 桌面启动器

一键在后台启动 [DeepSeek Harness](https://github.com/deepseek-ai) Web GUI（默认 `http://127.0.0.1:3080`），就绪后自动用 **Google Chrome** 打开（找不到 Chrome 时回退系统默认浏览器）。双击即用，无窗口闪烁；已运行时不会重复启动。

## 文件说明

| 文件 | 作用 |
| --- | --- |
| `start-dsh.ps1` | 启动主逻辑（检测已运行 → 隐藏后台启动 → 等待就绪 → 打开浏览器） |
| `restart-dsh.ps1` | 分离式重启助手（杀旧实例 → 用相同命令启动新实例 → 轮询就绪） |
| `启动 DeepSeek Harness.vbs` | 零窗口闪烁的启动入口（调用同目录下的 `start-dsh.ps1`） |
| `README.md` | 本说明 |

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

## 日志

启动过程输出保存在：

- `%USERPROFILE%\.dsh\launcher-logs\web.stdout.log`
- `%USERPROFILE%\.dsh\launcher-logs\web.stderr.log`

每次启动会覆盖旧日志。

## 注意事项

- 启动器依赖 `dsh` 在 PATH 中，或 Node.js 的 `npx` 可用；首次冷启动若需安装依赖
  可能超过 120 秒，超时后请查看日志确认进度。
- 数据目录默认是 `%USERPROFILE%\.dsh`（可用环境变量 `DSH_HOME` 覆盖）。
