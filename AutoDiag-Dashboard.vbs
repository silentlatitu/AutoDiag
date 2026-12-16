' ============================================================
'  AutoDiag 管理大屏 · 静默启动器
'  1) 后台启动采集服务
'  2) 轮询等待端口就绪(最多 40 秒)
'  3) 就绪后再打开浏览器
'  用法: wscript.exe AutoDiag-Dashboard.vbs [端口] [绑定地址]
' ============================================================

Option Explicit

Dim fso, shell, scriptDir, srv, psExe, port, bind, cmd
Dim tries, ready
Set fso   = CreateObject("Scripting.FileSystemObject")
Set shell = CreateObject("WScript.Shell")

scriptDir = fso.GetParentFolderName(WScript.ScriptFullName)
srv = fso.BuildPath(scriptDir, "src\dashboard_server.ps1")

If Not fso.FileExists(srv) Then
    MsgBox "找不到 dashboard_server.ps1" & vbCrLf & srv, 16, "AutoDiag"
    WScript.Quit 1
End If

port = "8787"
bind = "127.0.0.1"
If WScript.Arguments.Count > 0 Then
    If Len(WScript.Arguments(0)) > 0 Then port = WScript.Arguments(0)
End If
If WScript.Arguments.Count > 1 Then
    If Len(WScript.Arguments(1)) > 0 Then bind = WScript.Arguments(1)
End If

psExe = shell.ExpandEnvironmentStrings("%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe")
If Not fso.FileExists(psExe) Then psExe = "powershell.exe"

cmd = """" & psExe & """ -NoProfile -NonInteractive -ExecutionPolicy Bypass " & _
      "-File """ & srv & """ -Port " & port & " -Bind " & bind & " -NoBrowser"

' 后台启动(隐藏窗口, 不等待)
shell.Run cmd, 0, False

' 轮询等待 HTTP 服务就绪
ready = False
For tries = 1 To 80
    WScript.Sleep 500
    If ProbeHttp(port) Then
        ready = True
        Exit For
    End If
Next

If ready Then
    shell.Run "http://127.0.0.1:" & port & "/cc.html", 1, False
Else
    MsgBox "服务在 40 秒内没能启动。" & vbCrLf & vbCrLf & _
           "请检查日志：" & vbCrLf & fso.BuildPath(scriptDir, "logs\dashboard.log") & vbCrLf & vbCrLf & _
           "也可能是端口 " & port & " 被占用。" & vbCrLf & _
           "可以手动运行：" & vbCrLf & _
           "  powershell -File src\dashboard_server.ps1 -Port 8788", 48, "AutoDiag"
End If

' ---------- 探测端口是否有 HTTP 服务 ----------
Function ProbeHttp(p)
    Dim http, url
    ProbeHttp = False
    url = "http://127.0.0.1:" & p & "/api/ping"
    On Error Resume Next
    Set http = CreateObject("MSXML2.ServerXMLHTTP.6.0")
    If Err.Number <> 0 Then
        Set http = CreateObject("MSXML2.XMLHTTP")
    End If
    Err.Clear
    http.setTimeouts 800, 800, 1500, 1500
    http.open "GET", url, False
    http.send
    If Err.Number = 0 Then
        If http.status = 200 Then ProbeHttp = True
    End If
    Err.Clear
    On Error GoTo 0
End Function
