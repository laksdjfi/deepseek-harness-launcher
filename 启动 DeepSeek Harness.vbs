' DeepSeek Harness desktop launcher (portable)
' Double-click to start DeepSeek Harness silently in the background,
' then auto-open the browser at http://127.0.0.1:3080 (or just open the
' browser if an instance is already running).
' Requirements: this .vbs and start-dsh.ps1 must stay in the same folder.
Option Explicit
Dim fso, shell, folder, ps1
Set fso   = CreateObject("Scripting.FileSystemObject")
Set shell = CreateObject("WScript.Shell")
folder = fso.GetParentFolderName(WScript.ScriptFullName)
ps1    = fso.BuildPath(folder, "start-dsh.ps1")
shell.Run "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File """ & ps1 & """", 0, False
