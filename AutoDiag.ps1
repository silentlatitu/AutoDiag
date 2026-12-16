#requires -version 5.1
<#
================================================================
  AutoDiag — 开机自动系统综合诊断
================================================================
  用法:
    powershell -NoProfile -ExecutionPolicy Bypass -File .\AutoDiag.ps1 [-Mode auto|full|light] [-Module 名称] [-NoTask]

  参数:
    -Mode auto    默认. 开机后 holdoff(默认30分钟) 内只跑轻量检测, 之后跑全量
    -Mode full    强制全量(含磁盘/GPU 负载测试)
    -Mode light   只跑轻量(不写盘, 不压负载)
    -Module X     只跑指定模块(调试用): SysReady / Hardware / Perf / Env / Network / Software / Logs / Security / WslVirt / Inventory / Summary
    -NoTask       不注册计划任务(只跑一次)
    -Quiet        不弹窗(用于计划任务)
================================================================
#>

[CmdletBinding()]
param(
    [ValidateSet('auto','full','light')]
    [string]$Mode = 'auto',
    [string]$Module = '',
    [switch]$NoTask,
    [switch]$Quiet
)

$ErrorActionPreference = 'Continue'
$global:ADFacts    = @{}
$global:ADRunKind  = $Mode
$global:ADRunHeavy = $true
$global:ADSmiFacts = $null
$global:ADModuleName = ''

# ---------- 基础路径 ----------
$Here = Split-Path -Parent $MyInvocation.MyCommand.Path
$LibDir = Join-Path $Here 'lib'
. (Join-Path $LibDir 'common.ps1')
. (Join-Path $LibDir 'parallel.ps1')
. (Join-Path $LibDir 'render.ps1')
. (Join-Path $LibDir 'row.ps1')
. (Join-Path $LibDir 'topic.ps1')

$Cfg = Get-ADConfig
$Ctx = New-ADRunContext -RunKind $Mode

# ============================================================
#  启动前处理: 延迟 / 电量 / holdoff
# ============================================================
function Invoke-ADPreflight {
    param($Cfg, [string]$Mode)

    $st = @{}
    if ($Cfg.Startup) { $st = $Cfg.Startup }

    # 开机时长
    $bootMins = -1
    try {
        $boot = (Get-CimInstance Win32_OperatingSystem).LastBootUpTime
        $bootMins = [int]((Get-Date) - [datetime]$boot).TotalMinutes
    } catch { }

    # 重量级判定
    $global:ADRunHeavy = $true
    if ($Mode -eq 'light') { $global:ADRunHeavy = $false }
    elseif ($Mode -eq 'auto') {
        $holdoff = if ($st.HoldoffMinutes) { [int]$st.HoldoffMinutes } else { 30 }
        if ($bootMins -ge 0 -and $bootMins -lt $holdoff) {
            $global:ADRunHeavy = $false
            Write-ADSay "  检测到距开机仅 $bootMins 分钟（holdoff=${holdoff}），本次按轻量模式执行" 'Yellow'
        }
    }

    # 电池
    try {
        $bat = Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($bat) {
            $pct = [int]$bat.EstimatedChargeRemaining
            $onAC = ($bat.BatteryStatus -in 2,6,7,8,9,3)
            $global:ADFacts['BatteryPct'] = $pct
            $global:ADFacts['OnAC'] = $onAC
            $minBat = if ($st.MinBattery) { [int]$st.MinBattery } else { 25 }
            if (-not $onAC -and $pct -lt $minBat) {
                $global:ADRunHeavy = $false
                Write-ADSay "  电池 $pct% 且未接电源，本次关闭重度测试" 'Yellow'
            }
        }
    } catch { }

    # 空闲等待(可选, 默认不启用, 避免开机后一直不跑)
    if ($st.IdleWaitMinutes -and [int]$st.IdleWaitMinutes -gt 0 -and $Mode -ne 'light') {
        $maxWait = [datetime]::Now.AddMinutes([int]$st.IdleWaitMinutes)
        while ([datetime]::Now -lt $maxWait) {
            try {
                $cpu = (Get-Counter '\Processor(_Total)\% Processor Time' -SampleInterval 1 -MaxSamples 1).CounterSamples[0].CookedValue
                if ($cpu -lt 15) { break }
            } catch { break }
            Start-Sleep -Seconds 5
        }
    }
}

# ============================================================
#  运行模块
# ============================================================
function Invoke-ADAllModules {
    param($Cfg, [string]$OnlyModule, $Ctx)

    # 检测器注册: 名称 -> 脚本文件
    $defs = [ordered]@{
        SysReady  = @{ File = '00_sysready.ps1';  Func = 'Invoke-ADModule-SysReady';  Heavy = $false }
        Hardware  = @{ File = '01_hardware.ps1';  Func = 'Invoke-ADModule-Hardware';  Heavy = $false }
        Perf      = @{ File = '02_perf.ps1';      Func = 'Invoke-ADModule-Perf';      Heavy = $true  }
        Env       = @{ File = '03_env.ps1';       Func = 'Invoke-ADModule-Env';       Heavy = $true  }
        Network   = @{ File = '04_network.ps1';   Func = 'Invoke-ADModule-Network';   Heavy = $false }
        Software  = @{ File = '05_software.ps1';  Func = 'Invoke-ADModule-Software';  Heavy = $false }
        Logs      = @{ File = '06_logs.ps1';      Func = 'Invoke-ADModule-Logs';      Heavy = $false }
        Security  = @{ File = '07_security.ps1';  Func = 'Invoke-ADModule-Security';  Heavy = $false }
        WslVirt   = @{ File = '08_wslvirt.ps1';   Func = 'Invoke-ADModule-WslVirt';   Heavy = $false }
        Inventory = @{ File = '09_inventory.ps1'; Func = 'Invoke-ADModule-Inventory'; Heavy = $false }
        DeepExtra = @{ File = '10_deepextra.ps1'; Func = 'Invoke-ADModule-DeepExtra'; Heavy = $false }
        SysInternals = @{ File = '11_sysinternals.ps1'; Func = 'Invoke-ADModule-Sysinternals'; Heavy = $false }
        Locate = @{ File = '12_locate.ps1'; Func = 'Invoke-ADModule-Locate'; Heavy = $false }
        Summary   = @{ File = '99_summary.ps1';   Func = 'Invoke-ADModule-Summary';   Heavy = $false }
    }

    $order = @('SysReady','Hardware','Perf','Env','Network','Software','Logs','Security','WslVirt','Inventory','DeepExtra','SysInternals','Locate','Summary')
    if ($OnlyModule) {
        if (-not $defs.Contains($OnlyModule)) {
            throw "未知模块: $OnlyModule（可用: $($order -join ', ')）"
        }
        $order = @($OnlyModule)
    }

    $threads = 4
    if ($Cfg.Startup -and $Cfg.Startup.Threads) { $threads = [int]$Cfg.Startup.Threads }
    $modTimeout = 900
    if ($Cfg.Startup -and $Cfg.Startup.ModuleTimeoutSec) { $modTimeout = [int]$Cfg.Startup.ModuleTimeoutSec }

    Initialize-ADParallel -Threads $threads

    foreach ($name in $order) {
        $def = $defs[$name]
        # 配置里关掉的模块
        if ($Cfg.Modules -and $Cfg.Modules.ContainsKey($name) -and -not $Cfg.Modules[$name] -and -not $OnlyModule) {
            Write-ADSay "  [跳过] $name （配置中已关闭）" 'DarkGray'
            Register-ADModule -Name $name -ScriptName $def.File -Body { } | Out-Null
            continue
        }
        # 轻量模式下 Perf 仍然跑(但内部会跳过磁盘)
        $scriptPath = Join-Path $AD.Src $def.File
        if (-not (Test-Path -LiteralPath $scriptPath)) {
            Write-ADSay "  [缺失] 模块文件 $($def.File)" 'Red'
            continue
        }

        Write-ADSay ''
        Write-ADSay ("▶ 运行模块 {0} ({1}) …" -f $name, $def.File) 'White'

        $funcName = $def.Func
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $lines = @()
        $status = 'ok'
        $err = $null
        try {
            # 在独立作用域里 dot-source 模块, 避免覆盖主控变量/函数
            $lines = @(& {
                param($sp, $fn, $c)
                . $sp
                $f = Get-Command $fn -ErrorAction SilentlyContinue
                if (-not $f) { throw "模块内没有定义 $fn" }
                & $fn -Cfg $c
            } $scriptPath $funcName $Cfg 2>&1 | ForEach-Object { "$_" })
        } catch {
            $status = 'fail'
            $err = $_.Exception.Message
            $lines = @("@@ERR 模块 $name 执行失败: $($err)")
        }
        $sw.Stop()

        $Ctx.Modules[$name] = [pscustomobject]@{
            Name = $name; Script = $def.File; Status = $status
            ms = $sw.ElapsedMilliseconds; Error = $err; lines = $lines.Count
        }

        # 解析并输出到控制台
        $parsed = ConvertFrom-ADModuleOutput -Lines $lines
        $secTitle = Get-ADModuleTitle $name
        $sec = Write-ADSection -Title $secTitle -Key $name
        foreach ($p in $parsed.Warnings) { if ($p -and $p.Trim()) { $Ctx.Warnings.Add("[$name] $p") } }
        foreach ($e in $parsed.Errors)   { if ($e -and $e.Trim()) { $Ctx.Errors.Add("[$name] $e") } }
        $plain = ConvertTo-ADPlainText -Parsed $parsed
        foreach ($l in $plain) {
            if ($l -eq '') { continue }
            Write-ADSay $l 'Gray'
        }
        $sec.Lines.AddRange([string[]](@($lines)))

        Write-ADSay ("  ✔ {0} 完成，用时 {1:N1} 秒" -f $name, ($sw.ElapsedMilliseconds / 1000)) 'Green'
    }

    Close-ADParallel
}

# ============================================================
#  报告生成
# ============================================================
function New-ADReports {
    param($Ctx, $Cfg, [string]$Mode)

    . (Join-Path $AD.Lib 'report.ps1')
    return (Write-ADReports -Ctx $Ctx -Cfg $Cfg -Mode $Mode)
}

# ============================================================
#  主流程
# ============================================================
function Invoke-ADMain {
    $startText = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')

    if (-not $Quiet) {
        Clear-Host
        Write-Host ''
        Write-Host '  ╔══════════════════════════════════════════════════════════╗' -ForegroundColor Cyan
        Write-Host '  ║     AutoDiag · 系统综合诊断（开机自动执行版）            ║' -ForegroundColor Cyan
        Write-Host '  ╚══════════════════════════════════════════════════════════╝' -ForegroundColor Cyan
        Write-Host ''
        Write-Host "   开始时间 : $startText" -ForegroundColor Gray
        Write-Host "   运行模式 : $Mode" -ForegroundColor Gray
        Write-Host "   管理员   : $(if (Test-ADAdmin) { '是' } else { '否' })" -ForegroundColor Gray
        Write-Host "   输出目录 : $($Ctx.RunDir)" -ForegroundColor Gray
        Write-Host ''
    }

    # 注册计划任务(首次运行)
    if (-not $NoTask) {
        try {
            . (Join-Path $AD.Lib 'task.ps1')
            Install-ADTask -Cfg $Cfg -Root $AD.Root -Quiet:$Quiet
        } catch {
            Write-ADSay "  [计划任务] 注册失败: $($_.Exception.Message)" 'Yellow'
        }
    }

    # 前置检查
    Invoke-ADPreflight -Cfg $Cfg -Mode $Mode

    # 跑模块
    Invoke-ADAllModules -Cfg $Cfg -OnlyModule $Module -Ctx $Ctx

    # 汇总计时(若没跑 Summary 模块, 这里补)
    if ($Ctx.Timer.IsRunning) { $Ctx.Timer.Stop() }

    # 生成报告
    $paths = New-ADReports -Ctx $Ctx -Cfg $Cfg -Mode $Mode

    Write-Host ''
    Write-Host '  ────────────────────────────────────────────────────────' -ForegroundColor Green
    Write-Host "  报告已生成，总耗时 $([math]::Round($Ctx.Timer.Elapsed.TotalSeconds,1)) 秒" -ForegroundColor Green
    foreach ($p in $paths) {
        if ($p) { Write-Host "    · $p" -ForegroundColor Green }
    }
    Write-Host '  ────────────────────────────────────────────────────────' -ForegroundColor Green
    Write-Host ''

    # 通知
    $notify = $true
    if ($Cfg.Output -and $Cfg.Output.ContainsKey('NotifyOnFinish')) { $notify = [bool]$Cfg.Output.NotifyOnFinish }
    if ($notify -and -not $Quiet) {
        try {
            $warnCount = @($Ctx.Warnings).Count
            # 托盘气泡不用第三方, 仅控制台标题
            $Host.UI.RawUI.WindowTitle = "AutoDiag 完成 · $warnCount 项警告"
        } catch { }
    }

    # 打开报告
    $openHtml = $false
    if ($Cfg.Output -and $Cfg.Output.ContainsKey('OpenReportHtml')) { $openHtml = [bool]$Cfg.Output.OpenReportHtml }
    if ($openHtml -and -not $Quiet) {
        $html = $paths | Where-Object { $_ -like '*.html' } | Select-Object -First 1
        if ($html) { Start-Process $html | Out-Null }
    }

    # 日志轮转
    try {
        . (Join-Path $AD.Lib 'report.ps1')
        Remove-ADOldReports -Cfg $Cfg -Ctx $Ctx
    } catch { }

    return $paths
}

$result = Invoke-ADMain
