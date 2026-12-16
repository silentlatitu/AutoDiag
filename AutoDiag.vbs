' ============================================================
'  AutoDiag 静默启动器 (VBS)
'  作用:
'    1) 以隐藏窗口方式调起 AutoDiag.ps1, 开机时完全无感
'    2) 作为计划任务的直接执行目标, 避免闪一下黑框
'  用法:  wscript.exe "AutoDiag.vbs" [auto|full|light]
' ============================================================

Option Explicit

Dim fso, shell, scriptDir, ps1, psExe, mode, cmd
Set fso   = CreateObject("Scripting.FileSystemObject")
Set shell = CreateObject("WScript.Shell")

scriptDir = fso.GetParentFolderName(WScript.ScriptFullName)
ps1 = fso.BuildPath(scriptDir, "AutoDiag.ps1")

If Not fso.FileExists(ps1) Then
    WScript.Quit 1
End If

' 参数: 第 0 个是模式
mode = "auto"
If WScript.Arguments.Count > 0 Then
    If Len(WScript.Arguments(0)) > 0 Then mode = WScript.Arguments(0)
End If

' 优先用系统自带 PowerShell 5.1 (兼容性最好)
psExe = shell.ExpandEnvironmentStrings("%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe")
If Not fso.FileExists(psExe) Then
    psExe = "powershell.exe"
End If

' 0 = 隐藏窗口, False = 不等待
cmd = """" & psExe & """ -NoProfile -NonInteractive -ExecutionPolicy Bypass " & _
      "-File """ & ps1 & """ -Mode " & mode & " -Quiet"

shell.Run cmd, 0, False
