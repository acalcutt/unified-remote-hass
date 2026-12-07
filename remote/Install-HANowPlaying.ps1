# Installs (or updates) the "HA Now Playing" remote on this PC's Unified Remote server, then reloads the server's
# remotes. Windows PowerShell 5.1; run it on the PC that runs Unified Remote Server.
#   powershell -ExecutionPolicy Bypass -File .\Install-HANowPlaying.ps1
$ErrorActionPreference = 'Stop'
$source = Join-Path $PSScriptRoot 'HA Now Playing'
$target = Join-Path $env:ProgramData 'Unified Remote\Remotes\Custom\HA Now Playing'

if (-not (Test-Path -LiteralPath (Join-Path $env:ProgramData 'Unified Remote\Remotes'))) {
    throw "Unified Remote Server doesn't look installed here (no $env:ProgramData\Unified Remote\Remotes)."
}
New-Item -ItemType Directory -Force -Path $target | Out-Null
Copy-Item -Path (Join-Path $source '*') -Destination $target -Force
Get-ChildItem -LiteralPath $target | Unblock-File
"Copied to $target"

# a helper from the old version keeps running until it notices the remote is gone; stop it so the new one starts
Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" |
    Where-Object { $_.CommandLine -like '*nowplaying.ps1*' -and $_.ProcessId -ne $PID } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force; "Stopped the old helper ($($_.ProcessId))" }

try {
    Invoke-WebRequest -UseBasicParsing 'http://127.0.0.1:9510/system/reload' -TimeoutSec 15 | Out-Null
    'Reloaded the remotes. Reload the Unified Remote integration in Home Assistant so it finds the new remote.'
} catch {
    "Couldn't reach the server's manager on port 9510 ($_). Open Unified Remote Server and click Reload Remotes."
}
