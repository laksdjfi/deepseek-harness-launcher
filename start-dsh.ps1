<#
================================================================================
 start-dsh.ps1 — 隐藏后台启动 DeepSeek Harness Web GUI，就绪后自动打开浏览器
================================================================================
 用法：
   - 日常使用：双击桌面的“启动 DeepSeek Harness.vbs”（零窗口闪烁）
   - 命令行调试：powershell -ExecutionPolicy Bypass -File start-dsh.ps1

 行为：
   1. 若 127.0.0.1:3080 已有实例在运行 → 只打开浏览器，退出
   2. 否则以隐藏窗口在后台启动 `dsh web --no-open`（node 直接运行，不依赖脆弱的
      npx 缓存路径；找不到 dsh 时自动回退到 `npx -y @deepseek-ai/dsh web --no-open`；
      --no-open 让服务端不再自己开默认浏览器，避免与第 3 步重复打开）
   3. 轮询等待端口就绪（最多 120 秒）→ 自动用 Google Chrome 打开
      （找不到 Chrome 时回退系统默认浏览器）
   4. 超时 → 弹出提示窗口，告知日志位置

 日志：%USERPROFILE%\.dsh\launcher-logs\web.stdout.log / web.stderr.log
       每次启动会覆盖旧日志。

 说明：-Port / -DshHome / -SkipBrowser 参数仅供测试与特殊情况使用，
       日常双击无需任何参数。
================================================================================
#>
[CmdletBinding()]
param(
    [int]$Port = 3080,
    [string]$DshHome = '',
    [switch]$SkipBrowser
)

$ErrorActionPreference = 'SilentlyContinue'

# 允许测试时指向临时 DSH 数据目录
if ($DshHome) { $env:DSH_HOME = $DshHome }

$Url    = "http://127.0.0.1:$Port"
$LogDir = Join-Path $env:USERPROFILE '.dsh\launcher-logs'
New-Item -ItemType Directory -Force -Path $LogDir | Out-Null
$StdoutLog = Join-Path $LogDir 'web.stdout.log'
$StderrLog = Join-Path $LogDir 'web.stderr.log'

# TCP 直连探测：最可靠的“端口是否有服务在监听”的判断
function Test-PortListening([int]$p) {
    try {
        $client = New-Object System.Net.Sockets.TcpClient
        $iar    = $client.BeginConnect('127.0.0.1', $p, $null, $null)
        $ok     = $iar.AsyncWaitHandle.WaitOne(400, $false)
        if ($ok) { $client.EndConnect($iar) }
        $client.Close()
        return [bool]$ok
    }
    catch {
        return $false
    }
}

# 定位 Google Chrome（注册表 App Paths → 常见安装位置）
function Get-ChromePath {
    $candidates = @(
        (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\chrome.exe' -ErrorAction SilentlyContinue).'(default)',
        (Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\App Paths\chrome.exe' -ErrorAction SilentlyContinue).'(default)',
        (Join-Path $env:ProgramFiles 'Google\Chrome\Application\chrome.exe'),
        (Join-Path ${env:ProgramFiles(x86)} 'Google\Chrome\Application\chrome.exe'),
        (Join-Path $env:LOCALAPPDATA 'Google\Chrome\Application\chrome.exe')
    )
    return $candidates | Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1
}

# 用 Google Chrome 打开（找不到 Chrome 时回退系统默认浏览器）
function Open-Browser([string]$u) {
    if ($SkipBrowser) { return }
    $chrome = Get-ChromePath
    if ($chrome) {
        Start-Process -FilePath $chrome -ArgumentList $u
    }
    else {
        Start-Process $u
    }
}

# 1) 端口已占用 → 说明实例已在运行，直接打开浏览器
if (Test-PortListening $Port) {
    Open-Browser $Url
    exit 0
}

# 2) 解析 dsh 的真实 node 入口（node_modules/.bin/dsh* shim → ../@deepseek-ai/dsh/lib/bin.js）
$node = (Get-Command node -ErrorAction SilentlyContinue | Select-Object -First 1).Source
if (-not $node) { $node = 'node.exe' }

$binJs = $null
$dshCmd = Get-Command dsh -ErrorAction SilentlyContinue | Select-Object -First 1
if ($dshCmd -and $dshCmd.Source) {
    $shimDir   = Split-Path $dshCmd.Source -Parent
    $candidate = Join-Path $shimDir '..\@deepseek-ai\dsh\lib\bin.js'
    if (Test-Path $candidate) { $binJs = (Resolve-Path $candidate).Path }
}

function Start-DshHidden([string]$exe, [string]$argsLine) {
    # 优先带日志重定向启动；日志目录不可写时降级为不带重定向，保证服务一定能起
    try {
        Start-Process -FilePath $exe -ArgumentList $argsLine -WindowStyle Hidden `
            -RedirectStandardOutput $StdoutLog -RedirectStandardError $StderrLog -ErrorAction Stop
        return $true
    }
    catch {
        try {
            Start-Process -FilePath $exe -ArgumentList $argsLine -WindowStyle Hidden -ErrorAction Stop
            return $true
        }
        catch {
            return $false
        }
    }
}

$started = $false
if ($binJs) {
    # 隐藏窗口、脱离本脚本独立运行；输出重定向到日志文件
    $argLine = '"' + $binJs + '" web --port ' + $Port + ' --no-open'
    $started = Start-DshHidden $node $argLine
}
else {
    # 兜底：npx 自动拉取最新版
    $npx = (Get-Command npx.cmd -ErrorAction SilentlyContinue | Select-Object -First 1).Source
    if (-not $npx) { $npx = 'npx.cmd' }
    $started = Start-DshHidden $npx ('-y @deepseek-ai/dsh web --port ' + $Port + ' --no-open')
}

if (-not $started) {
    if (-not $SkipBrowser) {
        $msg = "DeepSeek Harness 无法启动（未找到 node/dsh）。请确认已安装 Node.js。"
        Start-Process -FilePath 'powershell.exe' `
            -ArgumentList @('-NoProfile', '-Command', "Write-Host '$msg'; Read-Host '按回车键关闭'")
    }
    exit 1
}

# 3) 等待端口就绪（最多 120 秒）
$deadline = (Get-Date).AddSeconds(120)
while ((Get-Date) -lt $deadline) {
    Start-Sleep -Milliseconds 500
    if (Test-PortListening $Port) {
        Start-Sleep -Milliseconds 800
        Open-Browser $Url
        exit 0
    }
}

# 4) 超时：弹出提示（附日志路径）
if (-not $SkipBrowser) {
    $msg = "DeepSeek Harness 启动超时（120 秒）。请检查日志：`n$StdoutLog`n$StderrLog"
    Start-Process -FilePath 'powershell.exe' `
        -ArgumentList @('-NoProfile', '-Command', "Write-Host '$msg'; Read-Host '按回车键关闭'")
}
exit 1
