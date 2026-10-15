Option Explicit
Dim shell, fso, scriptPath, command, arg
Set shell = CreateObject("WScript.Shell")
Set fso = CreateObject("Scripting.FileSystemObject")
scriptPath = fso.BuildPath(fso.GetParentFolderName(WScript.ScriptFullName), "Launcher.ps1")
command = """" & shell.ExpandEnvironmentStrings("%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe") & """ -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File """ & scriptPath & """ -Quiet"
For Each arg In WScript.Arguments
    If LCase(arg) = "-startup" Then command = command & " -Startup"
Next
' Start hidden from the outset; never create a cmd.exe or visible console.
shell.Run command, 0, False
