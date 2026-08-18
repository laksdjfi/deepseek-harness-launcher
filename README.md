# DeepSeek Harness 桌面启动器

一键在后台启动 [DeepSeek Harness](https://github.com/deepseek-ai) Web GUI（默认 `http://127.0.0.1:3080`）并自动打开浏览器。双击即用，无窗口闪烁；已运行时不会重复启动。

## 文件说明

| 文件 | 作用 |
| --- | --- |
| `start-dsh.ps1` | 启动主逻辑（检测已运行 → 隐藏后台启动 → 等待就绪 → 打开浏览器） |
| `启动 DeepSeek Harness.vbs` | 零窗口闪烁的启动入口（调用同目录下的 `start-dsh.ps1`） |
| `README.md` | 本说明 |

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
2. 没有则通过 `node <@deepseek-ai/dsh 包>/lib/bin.js web --port 3080` 以隐藏窗口在后台
   启动（从 PATH 中的 `dsh` 解析出真实入口，不依赖 npx 缓存里的版本化路径；
   找不到 `dsh` 时自动回退 `npx -y @deepseek-ai/dsh web`）。
3. 轮询等待端口就绪（最多 120 秒）→ 自动打开默认浏览器。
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
