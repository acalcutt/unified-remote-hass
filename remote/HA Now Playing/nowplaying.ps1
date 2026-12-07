# Background helper for the "HA Now Playing" Unified Remote remote (Windows PowerShell 5.1).
# Reads Windows' media sessions (what the volume flyout shows: browsers, Spotify, most players) about once a second
# and writes them to $StateFile as JSON. Carries out play/pause/next/previous/stop lines that remote.lua appends to
# $CommandFile. Exits when $BeatFile hasn't been touched for 30 seconds (the remote is gone).
param(
    [Parameter(Mandatory)] [string]$StateFile,
    [Parameter(Mandatory)] [string]$CommandFile,
    [Parameter(Mandatory)] [string]$BeatFile
)
$ErrorActionPreference = 'Stop'

# one helper per user session
$mutex = New-Object System.Threading.Mutex($false, 'Local\HANowPlayingHelper')
try {
    if (-not $mutex.WaitOne(0)) { exit 0 }
} catch [System.Threading.AbandonedMutexException] { }  # a helper that crashed; this one owns it now

Add-Type -AssemblyName System.Runtime.WindowsRuntime
$asTask = [System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
    $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and
    $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1' } | Select-Object -First 1
function Wait-WinRt($operation, [Type]$resultType) {
    $task = $asTask.MakeGenericMethod($resultType).Invoke($null, @($operation))
    [void]$task.Wait(5000)
    $task.Result
}
$null = [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager, Windows.Media.Control, ContentType = WindowsRuntime]
$managerType = [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager]
$propsType = [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionMediaProperties]
$manager = Wait-WinRt ($managerType::RequestAsync()) $managerType
$utf8 = New-Object System.Text.UTF8Encoding($false)

function Get-AppName([string]$id) {
    switch -Regex ($id) {
        'chrome' { return 'Chrome' }
        'msedge|MicrosoftEdge' { return 'Edge' }
        'firefox|308046B0AF4A39CB' { return 'Firefox' }
        'brave' { return 'Brave' }
        'opera' { return 'Opera' }
        'vlc|VideoLAN' { return 'VLC' }
        'spotify' { return 'Spotify' }
        default { return ($id -replace '\.exe$', '') }
    }
}

function Get-Session {
    # the session Windows treats as current; else one that's playing
    $session = $manager.GetCurrentSession()
    if ($null -eq $session) {
        $session = @($manager.GetSessions()) | Where-Object { $_.GetPlaybackInfo().PlaybackStatus -eq 'Playing' } |
            Select-Object -First 1
    }
    $session
}

function Get-State {
    $session = Get-Session
    if ($null -ne $session) {
        $props = Wait-WinRt ($session.TryGetMediaPropertiesAsync()) $propsType
        $info = $session.GetPlaybackInfo()
        $time = $session.GetTimelineProperties()
        $status = [string]$info.PlaybackStatus
        $position = $time.Position.TotalSeconds
        # apps report the position now and then; carry it forward while playing
        if ($status -eq 'Playing' -and $time.LastUpdatedTime.Year -gt 2000) {
            $position += ([DateTimeOffset]::Now - $time.LastUpdatedTime).TotalSeconds
        }
        $duration = ($time.EndTime - $time.StartTime).TotalSeconds
        if ($duration -le 0) { $position = 0; $duration = 0 }
        $position = [math]::Min([math]::Max($position, 0), $duration)
        return @{
            source = 'session'; app = (Get-AppName $session.SourceAppUserModelId); status = $status
            title = [string]$props.Title; artist = [string]$props.Artist; album = [string]$props.AlbumTitle
            position = [math]::Round($position); duration = [math]::Round($duration)
        }
    }
    # VLC 3 doesn't report to Windows; its window title has the file name, but not whether it's paused
    $vlc = Get-Process vlc -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowTitle } | Select-Object -First 1
    if ($vlc -and $vlc.MainWindowTitle -ne 'VLC media player') {
        return @{ source = 'window'; app = 'VLC'; status = 'Unknown'; title = ($vlc.MainWindowTitle -replace ' - VLC media player$', '')
            artist = ''; album = ''; position = 0; duration = 0 }
    }
    return @{ source = 'none'; app = ''; status = 'Nothing playing'; title = ''; artist = ''; album = ''; position = 0; duration = 0 }
}

function Invoke-MediaCommand([string]$command) {
    $session = Get-Session
    if ($null -eq $session) { return }
    $operation = switch ($command) {
        'play' { $session.TryPlayAsync() }
        'pause' { $session.TryPauseAsync() }
        'play_pause' { $session.TryTogglePlayPauseAsync() }
        'next' { $session.TrySkipNextAsync() }
        'previous' { $session.TrySkipPreviousAsync() }
        'stop' { $session.TryStopAsync() }
        default { $null }
    }
    if ($null -ne $operation) { [void](Wait-WinRt $operation ([bool])) }
}

$seq = 0
$tick = 0
$work = "$CommandFile.work"
try {
    while ($true) {
        if (-not (Test-Path -LiteralPath $BeatFile) -or
            ((Get-Date) - (Get-Item -LiteralPath $BeatFile).LastWriteTime).TotalSeconds -gt 30) { break }

        if (Test-Path -LiteralPath $CommandFile) {
            try {
                $age = ((Get-Date) - (Get-Item -LiteralPath $CommandFile).LastWriteTime).TotalSeconds
                Move-Item -LiteralPath $CommandFile -Destination $work -Force
                $commands = @(Get-Content -LiteralPath $work | Where-Object { $_ })
                Remove-Item -LiteralPath $work -Force
                # commands left from before this helper started are out of date: drop them
                if ($age -le 15) { foreach ($c in $commands) { Invoke-MediaCommand $c.Trim() } }
                $tick = 0  # report the result straight away
            } catch { }
        }

        if ($tick -le 0) {
            $state = try { Get-State } catch { @{ source = 'error'; app = ''; status = 'Unknown'; title = ''; artist = ''; album = ''; position = 0; duration = 0; error = "$_" } }
            $seq++
            $state.seq = $seq
            $tmp = "$StateFile.tmp"
            try {
                [System.IO.File]::WriteAllText($tmp, ($state | ConvertTo-Json -Compress), $utf8)
                # a whole file at once, so the remote never reads half of one
                if (Test-Path -LiteralPath $StateFile) { [System.IO.File]::Replace($tmp, $StateFile, [NullString]::Value) }
                else { [System.IO.File]::Move($tmp, $StateFile) }
            } catch { }
            $tick = 4
        }
        $tick--
        Start-Sleep -Milliseconds 250
    }
} finally {
    $mutex.ReleaseMutex()
}
