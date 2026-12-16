# ============================================================
#  AutoDiag 计划任务注册 / 卸载
#  - 触发: 系统启动 + 用户登录 两条(登录更可靠, 能拿到桌面/用户环境)
#  - 优先级: 延迟若干分钟, 确保内核/火绒/驱动加载完成
#  - 运行身份: HighestAvailable, 不弹 UAC
#  - 条件: 不因电池停止(由脚本内部判断), 不因空闲停止
# ============================================================

$script:ADTaskName = 'AutoDiag-Startup'

function Get-ADTaskInfo {
    param([string]$Name = $script:ADTaskName)
    return (Get-ScheduledTask -TaskName $Name -ErrorAction SilentlyContinue)
}

function Install-ADTask {
    param($Cfg, [string]$Root, [switch]$Quiet)

    $name = $script:ADTaskName
    if ($Cfg.Startup -and $Cfg.Startup.TaskName) { $name = [string]$Cfg.Startup.TaskName }
    $delay = 3
    if ($Cfg.Startup -and $Cfg.Startup.DelayMinutes) { $delay = [int]$Cfg.Startup.DelayMinutes }

    $mainPsh = Join-Path $Root 'AutoDiag.ps1'
    if (-not (Test-Path -LiteralPath $mainPsh)) {
        Write-ADSay '  [计划任务] 找不到 AutoDiag.ps1，跳过注册' 'Yellow'
        return
    }

    $exist = Get-ADTaskInfo -Name $name
    if ($exist) {
        Write-ADSay "  [计划任务] '$name' 已存在，跳过注册（如需重建请先运行 AutoDiag-任务管理.bat 卸载）" 'DarkGray'
        return
    }

    # 优先用 VBS 静默启动(无黑框), 没有则退回 powershell.exe
    $vbs = Join-Path $Root 'AutoDiag.vbs'
    if (Test-Path -LiteralPath $vbs) {
        $exe = Join-Path $env:SystemRoot 'System32\wscript.exe'
        $arg = "//nologo `"$vbs`" auto"
    } else {
        $exe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        $arg = "-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$mainPsh`" -Mode auto -Quiet"
    }

    try {
        $action = New-ScheduledTaskAction -Execute $exe -Argument $arg -WorkingDirectory $Root

        # 两条触发器: 开机后 N 分钟 + 登录后 N 分钟
        $trgBoot = New-ScheduledTaskTrigger -AtStartup
        $trgBoot.Delay = "PT${delay}M"
        $trgLogon = New-ScheduledTaskTrigger -AtLogOn
        $trgLogon.Delay = "PT$([math]::Max(1,$delay))M"

        $principal = New-ScheduledTaskPrincipal -UserId "$env:USERDOMAIN\$env:USERNAME" -LogonType Interactive -RunLevel Highest
        $settings = New-ScheduledTaskSettingsSet `
            -AllowStartIfOnBatteries `
            -DontStopIfGoingOnBatteries `
            -StartWhenAvailable `
            -ExecutionTimeLimit (New-TimeSpan -Hours 3) `
            -MultipleInstances IgnoreNew `
            -Priority 6
        # 空闲设置: 不要因为系统空闲就停止任务(部分系统不支持该 cmdlet, 用属性兜底)
        try { $settings.IdleSettings.StopOnIdleEnd = $false } catch { }
        try { $settings.DisallowStartIfOnBatteries = $false } catch { }
        try { $settings.StopIfGoingOnBatteries = $false } catch { }

        $desc = '开机后自动执行系统综合诊断(硬件/网络/环境/软件/日志)，报告输出到桌面 AutoDiag 文件夹。删除本任务即关闭开机自检。'
        Register-ScheduledTask -TaskName $name -Action $action -Trigger @($trgBoot, $trgLogon) `
            -Principal $principal -Settings $settings -Description $desc -Force | Out-Null

        Write-ADSay "  [计划任务] 已注册 '$name'（开机后延迟 ${delay} 分钟执行）" 'Green'
        if (-not $Quiet) {
            $t = Get-ADTaskInfo -Name $name
            if ($t) { Write-ADSay "  [计划任务] 状态: $($t.State)" 'DarkGray' }
        }
    } catch {
        Write-ADSay "  [计划任务] 注册失败: $($_.Exception.Message)" 'Red'
        Write-ADSay '              可右键「AutoDiag-任务-安装.bat」→ 以管理员身份运行' 'Yellow'
    }
}

function Uninstall-ADTask {
    param([string]$Name = $script:ADTaskName)
    $t = Get-ADTaskInfo -Name $Name
    if (-not $t) {
        Write-Host "任务 '$Name' 不存在" -ForegroundColor Yellow
        return $false
    }
    try {
        Unregister-ScheduledTask -TaskName $Name -Confirm:$false -ErrorAction Stop
        Write-Host "已删除计划任务 '$Name'" -ForegroundColor Green
        return $true
    } catch {
        Write-Host "删除失败: $($_.Exception.Message)" -ForegroundColor Red
        return $false
    }
}
