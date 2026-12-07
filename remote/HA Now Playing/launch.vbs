' Starts nowplaying.ps1 with no window at all (a console window would flash on the screen).
' remote.lua opens this file; the paths match the ones remote.lua uses.
Set shell = CreateObject("WScript.Shell")
folder = CreateObject("Scripting.FileSystemObject").GetParentFolderName(WScript.ScriptFullName)
temp = shell.ExpandEnvironmentStrings("%TEMP%")
q = Chr(34)
shell.Run "powershell.exe -NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File " _
    & q & folder & "\nowplaying.ps1" & q & " " _
    & q & temp & "\ha-nowplaying-state.json" & q & " " _
    & q & temp & "\ha-nowplaying-commands.txt" & q & " " _
    & q & temp & "\ha-nowplaying-heartbeat.txt" & q, 0, False
