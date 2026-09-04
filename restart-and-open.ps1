<#
 ================================================================================
 restart-and-open.ps1 - detached one-shot "clean restart + open browser"
 ================================================================================
 Kills the instance listening on the target port (after DelaySec), starts a new
 instance through restart-dsh.ps1 (engine auto-follow, stdout captured to
 web.stdout.log), then opens the browser with the tokenized URL via
 start-dsh.ps1.

 Intended to be launched fully detached (e.g. through Win32_Process.Create) so
 it survives the death of the process tree it was scheduled from.

 Pure ASCII on purpose, like restart-dsh.ps1.
 ================================================================================
#>
param(
    [int]$Port = 3080,
    [int]$DelaySec = 12
)

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$status = Join-Path $here 'restart-status.txt'
$restart = Join-Path $here 'restart-dsh.ps1'
$start   = Join-Path $here 'start-dsh.ps1'

& $restart -ReallyRun -DelaySec $DelaySec -Port $Port -StatusPath $status
$restartExit = $LASTEXITCODE

# restart-dsh.ps1 leaves the new server ready; now open the browser with the
# tokenized URL (start-dsh.ps1 parses it from web.stdout.log).
& $start -Port $Port
exit 0
