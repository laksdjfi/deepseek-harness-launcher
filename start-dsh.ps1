<#
================================================================================
 start-dsh.ps1 — 隐藏后台启动 DeepSeek Harness Web GUI，就绪后自动打开浏览器
================================================================================
 用法：
   - 日常使用：双击桌面的“启动 DeepSeek Harness.vbs”（零窗口闪烁）
   - 命令行调试：powershell -ExecutionPolicy Bypass -File start-dsh.ps1

 行为：
   1. 若 127.0.0.1:3080 已有实例在运行 → 只打开浏览器，退出
   2. 引擎自动跟进（升级）：启动前用 `npm view` 查询官方最新版 @deepseek-ai/dsh；
      默认源失败自动回退 npmmirror 镜像；仍失败则沿用本地引擎并记入 launcher.log
   3. 启动引擎：PATH 上的全局 dsh 已是最新版 → 直接用 node 运行（快）；否则用
      `npx -y @deepseek-ai/dsh@<最新版> web --no-open` 启动（首次自动下载并写入
      npx 缓存，之后命中缓存）。找不到全局 dsh 时同样走 npx。
      `--no-open` 让服务端不再自己开默认浏览器，避免与第 4 步重复打开
   4. 以隐藏窗口在后台启动，轮询等待端口就绪（最多 120 秒）→ 自动用 Google Chrome
      打开（找不到 Chrome 时回退系统默认浏览器）
   5. 超时 → 弹出提示窗口，告知日志位置

 说明：-Port / -DshHome / -SkipBrowser / -SkipEngineCheck / -DryRun 参数仅供测试与
       特殊情况使用，日常双击无需任何参数。
 日志：web.stdout.log / web.stderr.log 为服务进程输出（每次启动覆盖）；
       启动器自身的版本决策另追加到 launcher.log（不覆盖）。
================================================================================
#>
[CmdletBinding()]
param(
    [int]$Port = 3080,
    [string]$DshHome = '',
    [switch]$SkipBrowser,
    # 跳过“启动前查询官方最新引擎版本”的联网检查（离线/测试用）
    [switch]$SkipEngineCheck,
    # 只打印本次将使用的引擎与启动命令，不真正启动（测试用）
    [switch]$DryRun
)

$ErrorActionPreference = 'SilentlyContinue'

# 允许测试时指向临时 DSH 数据目录
if ($DshHome) { $env:DSH_HOME = $DshHome }

$Url    = "http://127.0.0.1:$Port"
$LogDir = Join-Path $env:USERPROFILE '.dsh\launcher-logs'
New-Item -ItemType Directory -Force -Path $LogDir | Out-Null
$StdoutLog = Join-Path $LogDir 'web.stdout.log'
$StderrLog = Join-Path $LogDir 'web.stderr.log'

# ===== 升级：launcher 自身决策日志（追加写，不覆盖服务日志）=====
$LauncherLog = Join-Path $LogDir 'launcher.log'
function Write-LauncherLog([string]$msg) {
    try { Add-Content -Path $LauncherLog -Value ('[' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + '] ' + $msg) -Encoding utf8 } catch { }
}

# ===== 升级：查询官方最新引擎版本（默认 registry 失败自动回退 npmmirror）=====
# 返回 [pscustomobject]@{ Version; Registry }；全部失败返回 $null（离线时启动不中断）
function Get-DshLatestVersion {
    $npm = (Get-Command npm.cmd -ErrorAction SilentlyContinue | Select-Object -First 1).Source
    if (-not $npm) { $npm = 'npm.cmd' }
    $baseArgs = @('view', '@deepseek-ai/dsh', 'version',
        '--fetch-timeout=8000', '--fetch-retries=0', '--no-audit', '--no-fund', '--loglevel=error')
    foreach ($extra in @(@(), @('--registry=https://registry.npmmirror.com'))) {
        try {
            $out = & $npm @baseArgs @extra 2>$null
            if ($LASTEXITCODE -ne 0) { continue }
            $ver = (($out | Select-Object -Last 1) -as [string]).Trim()
            if ($ver -match '^\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?$') {
                return [pscustomobject]@{
                    Version  = $ver
                    Registry = if ($extra.Count -gt 0) { 'npmmirror' } else { 'default' }
                }
            }
        }
        catch { }
    }
    return $null
}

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

# 修复：dsh web 每次启动会生成随机访问 token（打印在 URL 里，?token=…，首次访问后
# 在浏览器种 cookie）。只打开裸地址会被拒（401 “authentication required”），所以这里
# 从服务 stdout 日志（web.stdout.log）里解析 dsh web 打印的那一行，取出带 token 的完整
# 访问地址；找不到（日志被覆盖/重定向失败等）才退回裸地址，并把情况写进 launcher.log。
function Get-AuthenticatedUrl([int]$MaxTries = 15) {
    for ($attempt = 0; $attempt -lt $MaxTries; $attempt++) {
        try {
            if (Test-Path $StdoutLog) {
                $text = Get-Content $StdoutLog -Raw -ErrorAction Stop
                if ($text) {
                    $m = [regex]::Match($text, 'https?://\S*[?&]token=[A-Za-z0-9_-]+')
                    if ($m.Success) {
                        Write-LauncherLog ('auth url: ' + $m.Value)
                        return $m.Value
                    }
                }
            }
        }
        catch { }
        if ($attempt -lt ($MaxTries - 1)) { Start-Sleep -Milliseconds 400 }
    }
    Write-LauncherLog 'auth url not found in web.stdout.log; opening the bare URL (may show authentication required)'
    return $Url
}

# 1) 端口已占用 → 说明实例已在运行，直接打开浏览器（尽力附带其 token）
if (Test-PortListening $Port) {
    Open-Browser (Get-AuthenticatedUrl -MaxTries 15)
    exit 0
}

# 2) 解析 node 与 PATH 上的全局 dsh（.bin/dsh* shim → ../@deepseek-ai/dsh/）
$node = (Get-Command node -ErrorAction SilentlyContinue | Select-Object -First 1).Source
if (-not $node) { $node = 'node.exe' }

$binJs = $null
$localDshVersion = ''
$dshCmd = Get-Command dsh -ErrorAction SilentlyContinue | Select-Object -First 1
if ($dshCmd -and $dshCmd.Source) {
    $shimDir   = Split-Path $dshCmd.Source -Parent
    $dshDir    = Join-Path $shimDir '..\@deepseek-ai\dsh'
    $candidate = Join-Path $dshDir 'lib\bin.js'
    if (Test-Path $candidate) {
        $binJs = (Resolve-Path $candidate).Path
        $pkgPath = Join-Path $dshDir 'package.json'
        if (Test-Path $pkgPath) {
            try { $localDshVersion = ((Get-Content $pkgPath -Raw | ConvertFrom-Json).version -as [string]) } catch { }
        }
    }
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

# 3) 引擎版本自动跟进（升级）：先查官方最新版（-SkipEngineCheck 跳过联网检查）
$useNpx     = (-not $binJs)   # 默认沿用旧策略：有全局 dsh 直接跑，没有才走 npx
$engineNote = ''
$dshSpec    = '@deepseek-ai/dsh'
$latestInfo = $null
if (-not $SkipEngineCheck) { $latestInfo = Get-DshLatestVersion }

if ($latestInfo) {
    Write-LauncherLog ('engine: latest @deepseek-ai/dsh = ' + $latestInfo.Version + ' (source: ' + $latestInfo.Registry + ')')
    if ($binJs -and $localDshVersion -eq $latestInfo.Version) {
        # 全局引擎已是最新 → 直接用 node 运行（快、无 npx 开销）
        $useNpx = $false
    }
    elseif ($binJs) {
        # 全局 dsh 偏旧 → 改用 npx 以精确最新版启动（缓存自动更新），不悄悄跑旧版
        $useNpx = $true
        $dshSpec = '@deepseek-ai/dsh@' + $latestInfo.Version
        $engineNote = 'PATH 上的全局 dsh 是 ' + $localDshVersion + '，非最新 ' + $latestInfo.Version + '；改用 npx 启动最新版'
    }
    else {
        # 没有全局 dsh → 用 npx 以精确最新版启动
        $useNpx = $true
        $dshSpec = '@deepseek-ai/dsh@' + $latestInfo.Version
    }
}
else {
    Write-LauncherLog 'engine: 无法连接 registry（默认源与 npmmirror 均失败），沿用本地/缓存引擎'
}

# 4) Dry-run：只打印决策，不真正启动（便于测试与排查）
if ($DryRun) {
    Write-Host '[dry-run] target port :' $Port
    Write-Host '[dry-run] node        :' $node
    if ($binJs) { Write-Host '[dry-run] local dsh   : v' $localDshVersion '(' $binJs ')' }
    else        { Write-Host '[dry-run] local dsh   : (PATH 上没有 dsh)' }
    if ($latestInfo) { Write-Host '[dry-run] latest      :' $latestInfo.Version '(source:' $latestInfo.Registry ')' }
    else             { Write-Host '[dry-run] latest      : (未知，离线或联网检查失败)' }
    if ($useNpx) { Write-Host '[dry-run] launch via  : npx -y' $dshSpec 'web --port' $Port '--no-open' }
    else         { Write-Host '[dry-run] launch via  : node "' $binJs '" web --port' $Port '--no-open' }
    if ($engineNote) { Write-Host '[dry-run] note        :' $engineNote }
    exit 0
}

# 5) 启动引擎（隐藏窗口、脱离本脚本独立运行；输出重定向到日志文件）
$started = $false
if ($engineNote) { Write-LauncherLog $engineNote }
if ($useNpx) {
    $npx = (Get-Command npx.cmd -ErrorAction SilentlyContinue | Select-Object -First 1).Source
    if (-not $npx) { $npx = 'npx.cmd' }
    # 版本查询走的是 npmmirror 时，把镜像源传给 npx 子进程，避免默认源不可达
    if ($latestInfo -and $latestInfo.Registry -eq 'npmmirror') { $env:npm_config_registry = 'https://registry.npmmirror.com' }
    $argLine = '-y ' + $dshSpec + ' web --port ' + $Port + ' --no-open'
    Write-LauncherLog ('starting: npx ' + $argLine)
    $started = Start-DshHidden $npx $argLine
}
else {
    $argLine = '"' + $binJs + '" web --port ' + $Port + ' --no-open'
    Write-LauncherLog ('starting: node ' + $argLine + '  (engine v' + $localDshVersion + ')')
    $started = Start-DshHidden $node $argLine
}

if (-not $started) {
    if (-not $SkipBrowser) {
        $msg = "DeepSeek Harness 无法启动（未找到 node/dsh）。请确认已安装 Node.js。"
        Start-Process -FilePath 'powershell.exe' `
            -ArgumentList @('-NoProfile', '-Command', "Write-Host '$msg'; Read-Host '按回车键关闭'")
    }
    exit 1
}

# 6) 等待端口就绪（最多 120 秒）
$deadline = (Get-Date).AddSeconds(120)
while ((Get-Date) -lt $deadline) {
    Start-Sleep -Milliseconds 500
    if (Test-PortListening $Port) {
        Start-Sleep -Milliseconds 800
        # 等服务把带 token 的访问地址打印进 web.stdout.log 后再打开浏览器
        Open-Browser (Get-AuthenticatedUrl -MaxTries 15)
        exit 0
    }
}

# 7) 超时：弹出提示（附日志路径）
if (-not $SkipBrowser) {
    $msg = "DeepSeek Harness 启动超时（120 秒）。请检查日志：`n$StdoutLog`n$StderrLog"
    Start-Process -FilePath 'powershell.exe' `
        -ArgumentList @('-NoProfile', '-Command', "Write-Host '$msg'; Read-Host '按回车键关闭'")
}
exit 1
