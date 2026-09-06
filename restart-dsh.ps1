<#
 ================================================================================
 restart-dsh.ps1 - detached restart helper for DeepSeek Harness Web GUI
 ================================================================================
 1. wait DelaySec (default 30s) so the caller's message is delivered first
 2. find the PID listening on the target port via netstat and kill it with
    taskkill /T /F  (Get-NetTCPConnection can return empty under sandboxes)
 3. start a new instance the same way start-dsh.ps1 does (engine policy: query
    the latest @deepseek-ai/dsh only to CHECK it - this helper never updates
    silently and never prompts; it keeps the "original" engine = the PATH dsh,
    else the version recorded in engine.version, else whatever npx resolves):
    node <dsh lib/bin.js> web --port <Port> --no-open  (hidden window, logs
    redirected; --no-open keeps the server from opening the default browser)
 4. poll until the port is ready (max 120s), then run an HTTP probe
 5. write progress into a status file (default: restart-status.txt next to
    this script)

 SAFETY: requires -ReallyRun; without it the script only records a dry-run.
 NOTE:   this file is pure ASCII on purpose, so Windows PowerShell 5.1 parses
         it regardless of the system ANSI codepage. It contains no machine- or
         user-specific paths - node/dsh are resolved from PATH at runtime.
 ================================================================================
#>
param(
    [switch]$ReallyRun,
    [int]$Port = 3080,
    [int]$DelaySec = 30,
    [string]$StatusPath = ''
)

$ErrorActionPreference = 'Continue'
if (-not $StatusPath) { $StatusPath = Join-Path $PSScriptRoot 'restart-status.txt' }

function Log([string]$msg) {
    $line = '[' + (Get-Date -Format 'HH:mm:ss') + '] ' + $msg
    Add-Content -Path $StatusPath -Value $line -Encoding utf8
}

New-Item -ItemType Directory -Force -Path (Split-Path $StatusPath -Parent) | Out-Null

if (-not $ReallyRun) {
    Set-Content -Path $StatusPath -Value ('=== DRY RUN, no action taken === ' + (Get-Date -Format o)) -Encoding utf8
    exit 0
}

Set-Content -Path $StatusPath -Value ('=== dsh web restart helper started ' + (Get-Date -Format o) + ' ===') -Encoding utf8
Log ('waiting ' + $DelaySec + 's before killing (caller message delivery window)')
Start-Sleep -Seconds $DelaySec
Log 'phase 1: killing old instances'

# 1) find the listener PID via netstat (Get-NetTCPConnection is unreliable in sandboxes)
function Get-ListenerPid([int]$port) {
    $lines = netstat -ano | Select-String (':' + $port + '\s') | Select-String 'LISTENING'
    $pids = @()
    foreach ($ln in $lines) {
        $parts = ($ln.ToString() -split '\s+') | Where-Object { $_ }
        if ($parts.Count -ge 5) { $pids += [int]$parts[$parts.Count - 1] }
    }
    return ($pids | Select-Object -Unique)
}

$listenerPids = @(Get-ListenerPid $Port)
if ($listenerPids.Count -eq 0) {
    Log ('no listener found on port ' + $Port + ' - nothing to kill')
}
foreach ($pidToKill in $listenerPids) {
    Log ('killing listener PID ' + $pidToKill + ' (tree)')
    & taskkill.exe /PID $pidToKill /T /F 2>&1 | Out-Null
}
Start-Sleep -Seconds 3

# 2) race guard: make sure nothing still holds the port
$still = @(Get-ListenerPid $Port)
if ($still.Count -gt 0) {
    foreach ($pidToKill in $still) {
        Log ('race guard: killing remaining listener PID ' + $pidToKill)
        & taskkill.exe /PID $pidToKill /T /F 2>&1 | Out-Null
    }
    Start-Sleep -Seconds 2
}
$still2 = @(Get-ListenerPid $Port)
if ($still2.Count -gt 0) { Log ('WARN: port ' + $Port + ' still held by PID(s) ' + ($still2 -join ',')) }
else                     { Log ('port ' + $Port + ' released') }

# 3) resolve node and the local (PATH) dsh entry - same logic as start-dsh.ps1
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

# 4) engine policy (keep in sync with start-dsh.ps1): query the official
#    latest once (default registry, then npmmirror fallback) only to CHECK it.
#    This helper NEVER updates silently: a restart keeps the "original"
#    engine - the PATH dsh if present, else the version recorded in
#    engine.version (written by start-dsh.ps1), else whatever npx resolves.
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

$EngineStateFile = Join-Path $PSScriptRoot 'engine.version'
function Read-EngineState {
    try { if (Test-Path $EngineStateFile) { return (Get-Content $EngineStateFile -Raw -ErrorAction Stop).Trim() } } catch { }
    return ''
}
function Write-EngineState([string]$version) {
    if ($version -eq '') { return }
    try { Set-Content -Path $EngineStateFile -Value $version -Encoding ascii -ErrorAction Stop } catch { }
}

$latestInfo = Get-DshLatestVersion
$originalVersion = $localDshVersion
if (-not $originalVersion) { $originalVersion = Read-EngineState }
$useNpx = $false
$dshSpec = '@deepseek-ai/dsh'
if ($latestInfo) {
    Log ('engine: latest @deepseek-ai/dsh = ' + $latestInfo.Version + ' (source: ' + $latestInfo.Registry + ')')
    if ($originalVersion -and $originalVersion -ne $latestInfo.Version) {
        Log ('newer version ' + $latestInfo.Version + ' available; restart keeps original ' + $originalVersion + ' (no silent update)')
    }
}
else {
    Log 'engine: cannot reach registry (default + npmmirror failed); keeping original engine'
}
# original selection: PATH dsh first, else recorded version pinned via npx,
# else npx default (first-run scenario)
if ($binJs) {
    $useNpx = $false
}
elseif ($originalVersion) {
    $useNpx = $true
    $dshSpec = '@deepseek-ai/dsh@' + $originalVersion
}
else {
    $useNpx = $true
}
# record the version that will actually run, for the next "original"
$launchV = ''
if ($useNpx) { if ($dshSpec -match '@([^@/]+)$') { $launchV = $Matches[1] } } else { $launchV = $localDshVersion }
if ($launchV) { Write-EngineState $launchV }

$logDir = Join-Path $env:USERPROFILE '.dsh\launcher-logs'
New-Item -ItemType Directory -Force -Path $logDir | Out-Null
$stdout = Join-Path $logDir 'web.stdout.log'
$stderr = Join-Path $logDir 'web.stderr.log'

$started = $false
if (-not $useNpx) {
    $argLine = '"' + $binJs + '" web --port ' + $Port + ' --no-open'
    try {
        $p = Start-Process -FilePath $node -ArgumentList $argLine -WindowStyle Hidden `
            -RedirectStandardOutput $stdout -RedirectStandardError $stderr -PassThru -ErrorAction Stop
        Log ('new server started (local engine v' + $localDshVersion + ') PID ' + $p.Id)
        $started = $true
    }
    catch { Log ('START FAILED: ' + $_.Exception.Message) }
}
if (-not $started) {
    # npx with an exact version spec (bare when offline) - cache auto-updates on new releases
    $npx = (Get-Command npx.cmd -ErrorAction SilentlyContinue | Select-Object -First 1).Source
    if (-not $npx) { $npx = 'npx.cmd' }
    if ($latestInfo -and $latestInfo.Registry -eq 'npmmirror') { $env:npm_config_registry = 'https://registry.npmmirror.com' }
    try {
        $p = Start-Process -FilePath $npx -ArgumentList ('-y ' + $dshSpec + ' web --port ' + $Port + ' --no-open') -WindowStyle Hidden `
            -RedirectStandardOutput $stdout -RedirectStandardError $stderr -PassThru -ErrorAction Stop
        Log ('new server started via npx PID ' + $p.Id)
        $started = $true
    }
    catch { Log ('NPX FALLBACK FAILED: ' + $_.Exception.Message) }
}
if (-not $started) { exit 1 }

# 4) poll for readiness (max 120s) via netstat + TCP probe
$deadline = (Get-Date).AddSeconds(120)
$ok = $false
while ((Get-Date) -lt $deadline) {
    Start-Sleep -Milliseconds 500
    $listenerNow = @(Get-ListenerPid $Port)
    if ($listenerNow.Count -gt 0) {
        try {
            $client = New-Object System.Net.Sockets.TcpClient
            $iar    = $client.BeginConnect('127.0.0.1', $Port, $null, $null)
            $ready  = $iar.AsyncWaitHandle.WaitOne(500, $false)
            if ($ready) { $client.EndConnect($iar); $client.Close(); $ok = $true; break }
            $client.Close()
        }
        catch {}
    }
}
if ($ok) {
    $listener2 = @(Get-ListenerPid $Port)
    Log ('READY: port ' + $Port + ' now held by PID(s) ' + ($listener2 -join ','))
    try {
        $resp = Invoke-WebRequest -Uri ('http://127.0.0.1:' + $Port) -UseBasicParsing -TimeoutSec 15
        Log ('HTTP probe: status ' + $resp.StatusCode + ', content length ' + $resp.Content.Length)
    }
    catch { Log ('HTTP probe failed: ' + $_.Exception.Message) }
}
else {
    Log ('TIMEOUT: port ' + $Port + ' not listening within 120s')
}
Log 'helper finished'
