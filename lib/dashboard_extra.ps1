# ============================================================
#  AutoDiag Dashboard · 扩展采集器
#  在原采集器基础上追加大量"填充"指标, 供指挥中心大屏使用
#  设计原则:
#    · 分级采样, 慢的不拖累快的
#    · 长缓存的项(型号/分区/服务清单)只取一次
#    · 所有 $script:* 变量顶部显式声明(StrictMode 2.0)
# ============================================================

# ---------------- 状态声明 ----------------
$script:DSXInitDone        = $false
$script:DSXCpuName         = ''
$script:DSXCpuVendor       = ''
$script:DSXCpuArch         = ''
$script:DSXCpuSockets      = 1
$script:DSXOsCaption       = ''
$script:DSXOsVersion       = ''
$script:DSXOsBuild         = ''
$script:DSXOsInstall       = ''
$script:DSXOsArch          = ''
$script:DSXGpuStatic       = @()
$script:DSXVolumesStatic   = @()
$script:DSXServicesAll     = @()
$script:DSXDrivers         = @()
$script:DSXStartupItems    = @()
$script:DSXUpdates         = @()
$script:DSXNickname        = ''
$script:DSXBootMarks       = @()
$script:DSXLastSlowFull    = [datetime]::MinValue
$script:DSXNetAdapters     = @()
$script:DSXErrors          = @()
$script:DSXErrorPrev       = $null
$script:DSXDiskQueues      = @{}
$script:DSXPageFaults      = $null
$script:DSXCacheBytes      = $null
$script:DSXHandles         = $null
$script:DSXThreads         = $null
$script:DSXProcesses       = 0
$script:DSXSessions        = @()
$script:DSXUsers           = @()
$script:DSXListening       = @()
$script:DSXConnTop         = @()
$script:DSXTcpStats        = $null
$script:DSXUptimeBase      = $null
$script:DSXSysPcDefined    = $false
$script:DSXSysPc           = [ordered]@{}
$script:DSXProcPrev        = $null
$script:DSXPorts           = @()
$script:DSXErrLog          = @()
$script:DSXAppLog          = @()
$script:DSXBaseClock       = 0
$script:DSXPhysCores       = 0
$script:DSXLogCores        = 0
$script:DSXCacheL2         = 0.0
$script:DSXCacheL3         = 0.0
$script:DSXManufacturer    = ''
$script:DSXModel           = ''
$script:DSXDomain          = ''
$script:DSXBootTime        = $null
$script:DSXGPUs            = @()
$script:DSXVolMap          = @{}
$script:DSXExtraCycle      = 0
$script:DSXExtraMid        = $null
$script:DSXFastDone        = $false
$script:DSXSlowDone        = $false
$script:DSXSlowStarted     = $false
$script:DSXSlowJob         = $null
$script:DSXInitDone        = $false

# ---------------- 初始化(只跑一次的重项) ----------------
# ---------------- 初始化: 第一段(轻, 首屏就要) ----------------
function Initialize-DSXFast {
    if ($script:DSXFastDone) { return }
    $script:DSXFastDone = $true

    try {
        $c = Get-CimInstance Win32_Processor -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($c) {
            $script:DSXCpuName = [string]$c.Name
            $script:DSXCpuVendor = [string]$c.Manufacturer
            $script:DSXCpuArch = "$($c.AddressWidth)-bit"
            $script:DSXBaseClock = [int]$c.MaxClockSpeed
            $script:DSXPhysCores = [int]$c.NumberOfCores
            $script:DSXLogCores = [int]$c.NumberOfLogicalProcessors
            $script:DSXCacheL2 = [double]$c.L2CacheSize * 1KB
            $script:DSXCacheL3 = [double]$c.L3CacheSize * 1KB
        }
    } catch { }

    try {
        $os = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
        if ($os) {
            $script:DSXOsCaption = [string]$os.Caption
            $script:DSXOsVersion = [string]$os.Version
            $script:DSXOsBuild = [string]$os.BuildNumber
            $script:DSXOsArch = [string]$os.OSArchitecture
            $script:DSXOsInstall = $(try { ([datetime]$os.InstallDate).ToString('yyyy-MM-dd') } catch { '' })
            $script:DSXBootTime = $(try { [datetime]$os.LastBootUpTime } catch { $null })
        }
    } catch { }

    try {
        $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue
        if ($cs) {
            $script:DSXManufacturer = [string]$cs.Manufacturer
            $script:DSXModel = [string]$cs.Model
            $script:DSXDomain = [string]$cs.Domain
        }
    } catch { }

    $gpus = @()
    try {
        foreach ($g in (Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue)) {
            $gpus += [pscustomobject]@{
                Name = [string]$g.Name
                Driver = [string]$g.DriverVersion
                DriverDate = $(try { ([datetime]$g.DriverDate).ToString('yyyy-MM-dd') } catch { '' })
                VramBytes = [double]$(if ($g.AdapterRAM) { $g.AdapterRAM } else { 0 })
                Resolution = $(if ($g.CurrentHorizontalResolution) { "$($g.CurrentHorizontalResolution)x$($g.CurrentVerticalResolution)" } else { '' })
                RefreshHz = [int]$(if ($g.CurrentRefreshRate) { $g.CurrentRefreshRate } else { 0 })
                Status = [string]$g.Status
            }
        }
    } catch { }
    $script:DSXGPUs = $gpus
}

# ---------------- 初始化: 第二段(重, 后台补) ----------------
function Initialize-DSXSlow {
    if ($script:DSXSlowDone) { return }
    $script:DSXSlowDone = $true

    $volMap = @{}
    try {
        foreach ($p in (Get-PhysicalDisk -ErrorAction SilentlyContinue)) {
            $key = ''
            try {
                $part = $p | Get-Partition -ErrorAction SilentlyContinue | Select-Object -First 1
                if ($part -and $part.DriveLetter) { $key = ([string]$part.DriveLetter) + ':' }
            } catch { }
            if ($key) {
                $volMap[$key] = [pscustomobject]@{
                    Media = [string]$p.MediaType
                    Health = [string]$p.HealthStatus
                    Model = [string]$p.FriendlyName
                    Bus = [string]$p.BusType
                }
            }
        }
    } catch { }
    $script:DSXVolMap = $volMap

    $svc = @()
    try {
        foreach ($s in (Get-Service -ErrorAction SilentlyContinue)) {
            $svc += [pscustomobject]@{
                Name = [string]$s.Name
                Display = [string]$s.DisplayName
                Status = [string]$s.Status
                StartType = [string]$s.StartType
            }
        }
    } catch { }
    $script:DSXServicesAll = $svc

    $drv = @()
    try {
        foreach ($d in (Get-CimInstance Win32_SystemDriver -ErrorAction SilentlyContinue)) {
            $drv += [pscustomobject]@{
                Name = [string]$d.Name
                Display = [string]$d.DisplayName
                State = [string]$d.State
                Start = [string]$d.StartMode
            }
        }
    } catch { }
    $script:DSXDrivers = $drv

    $st = @()
    $runKeys = @(
        @{ K = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run'; T = 'HKLM' },
        @{ K = 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run'; T = 'HKLM32' },
        @{ K = 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run'; T = 'HKCU' }
    )
    foreach ($r in $runKeys) {
        try {
            $rp = Get-ItemProperty -Path $r.K -ErrorAction SilentlyContinue
            if ($rp) {
                foreach ($pn in $rp.PSObject.Properties) {
                    if ($pn.Name -like 'PS*') { continue }
                    $st += [pscustomobject]@{ Name = $pn.Name; Type = $r.T; Command = [string]$pn.Value }
                }
            }
        } catch { }
    }
    $script:DSXStartupItems = $st

    $up = @()
    try {
        foreach ($h in (Get-HotFix -ErrorAction SilentlyContinue | Sort-Object InstalledOn -Descending | Select-Object -First 12)) {
            $up += [pscustomobject]@{
                Id = [string]$h.HotFixID
                Date = $(try { ([datetime]$h.InstalledOn).ToString('yyyy-MM-dd') } catch { '' })
                Desc = [string]$h.Description
            }
        }
    } catch { }
    $script:DSXUpdates = $up

    $na = @()
    try {
        foreach ($a in (Get-NetAdapter -ErrorAction SilentlyContinue)) {
            $na += [pscustomobject]@{
                Name = [string]$a.Name
                Desc = [string]$a.InterfaceDescription
                Speed = [string]$a.LinkSpeed
                Status = [string]$a.Status
                Mac = [string]$a.MacAddress
            }
        }
    } catch { }
    $script:DSXNetAdapters = $na

    try {
        $script:DSXUsers = @(quser 2>$null | Select-Object -Skip 1 | ForEach-Object { ($_ -replace '\s+', ' ').Trim() })
    } catch { $script:DSXUsers = @() }
}

function Initialize-DSX {
    Initialize-DSXFast
    Initialize-DSXSlow
}

# ---------------- 后台执行慢初始化 ----------------
function Start-DSXSlowInBackground {
    if ($script:DSXSlowStarted) { return }
    $script:DSXSlowStarted = $true
    try {
        $rs = [runspacefactory]::CreateRunspace()
        $rs.ApartmentState = 'MTA'
        $rs.ThreadOptions = 'ReuseThread'
        $rs.Open()
        $ps = [powershell]::Create()
        $ps.Runspace = $rs
        [void]$ps.AddScript({
            $o = @{}
            # 服务
            $svc = @()
            try {
                foreach ($s in (Get-Service -ErrorAction SilentlyContinue)) {
                    $svc += @{ Name = [string]$s.Name; Display = [string]$s.DisplayName; Status = [string]$s.Status; StartType = [string]$s.StartType }
                }
            } catch { }
            $o.Services = $svc
            # 驱动
            $drv = @()
            try {
                foreach ($d in (Get-CimInstance Win32_SystemDriver -ErrorAction SilentlyContinue)) {
                    $drv += @{ Name = [string]$d.Name; State = [string]$d.State; Start = [string]$d.StartMode }
                }
            } catch { }
            $o.Drivers = $drv
            # 启动项
            $st = @()
            try {
                $p = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run' -ErrorAction SilentlyContinue
                if ($p) { foreach ($pn in $p.PSObject.Properties) { if ($pn.Name -notlike 'PS*') { $st += @{ Name = $pn.Name; Type = 'HKLM'; Command = [string]$pn.Value } } } }
            } catch { }
            try {
                $p = Get-ItemProperty 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run' -ErrorAction SilentlyContinue
                if ($p) { foreach ($pn in $p.PSObject.Properties) { if ($pn.Name -notlike 'PS*') { $st += @{ Name = $pn.Name; Type = 'HKCU'; Command = [string]$pn.Value } } } }
            } catch { }
            $o.Startup = $st
            # 分区介质
            $vol = @{}
            try {
                foreach ($pd in (Get-PhysicalDisk -ErrorAction SilentlyContinue)) {
                    try {
                        $part = $pd | Get-Partition -ErrorAction SilentlyContinue | Select-Object -First 1
                        if ($part -and $part.DriveLetter) {
                            $vol[([string]$part.DriveLetter) + ':'] = @{ Media = [string]$pd.MediaType; Model = [string]$pd.FriendlyName }
                        }
                    } catch { }
                }
            } catch { }
            $o.VolMap = $vol
            # 网卡
            $na = @()
            try {
                foreach ($a in (Get-NetAdapter -ErrorAction SilentlyContinue)) {
                    $na += @{ Name = [string]$a.Name; Desc = [string]$a.InterfaceDescription; Speed = [string]$a.LinkSpeed }
                }
            } catch { }
            $o.Adapters = $na
            return $o
        })
        $h = $ps.BeginInvoke()
        $script:DSXSlowJob = [pscustomobject]@{ PS = $ps; Handle = $h; Runspace = $rs; Done = $false }
    } catch {
        $script:DSXSlowStarted = $false
    }
}

function Receive-DSXSlow {
    if (-not $script:DSXSlowJob -or $script:DSXSlowJob.Done) { return }
    $j = $script:DSXSlowJob
    if (-not $j.Handle.IsCompleted) { return }
    try {
        $res = $j.PS.EndInvoke($j.Handle)
        $d = $null
        if ($res -and $res.Count -gt 0) { $d = $res[0] }
        if ($d) {
            $arr = @()
            foreach ($s in $d.Services) {
                $arr += [pscustomobject]@{ Name = $s.Name; Display = $s.Display; Status = $s.Status; StartType = $s.StartType }
            }
            $script:DSXServicesAll = $arr
            $arr2 = @()
            foreach ($x in $d.Drivers) {
                $arr2 += [pscustomobject]@{ Name = $x.Name; Display = $x.Name; State = $x.State; Start = $x.Start }
            }
            $script:DSXDrivers = $arr2
            $arr3 = @()
            foreach ($x in $d.Startup) {
                $arr3 += [pscustomobject]@{ Name = $x.Name; Type = $x.Type; Command = $x.Command }
            }
            $script:DSXStartupItems = $arr3
            $vm = @{}
            foreach ($k in $d.VolMap.Keys) {
                $vm[$k] = [pscustomobject]@{ Media = $d.VolMap[$k].Media; Health = ''; Model = $d.VolMap[$k].Model; Bus = '' }
            }
            $script:DSXVolMap = $vm
            $arr4 = @()
            foreach ($x in $d.Adapters) {
                $arr4 += [pscustomobject]@{ Name = $x.Name; Desc = $x.Desc; Speed = $x.Speed; Status = ''; Mac = '' }
            }
            $script:DSXNetAdapters = $arr4
            $script:DSXSlowDone = $true
        }
    } catch { }
    try { $j.PS.Dispose() } catch { }
    try { $j.Runspace.Dispose() } catch { }
    $j.Done = $true
}

# ---------------- 错误日志(最近 N 条) ----------------
function Get-DSXErrors {
    param([int]$Max = 25)
    $out = @()
    try {
        $ev = Get-WinEvent -FilterHashtable @{ LogName = 'System'; Level = 1,2; StartTime = (Get-Date).AddHours(-48) } -MaxEvents ($Max * 2) -ErrorAction Stop
        foreach ($e in ($ev | Select-Object -First $Max)) {
            $msg = ''
            try { $msg = ($e.Message -replace '\s+', ' ') } catch { }
            if ($msg.Length -gt 160) { $msg = $msg.Substring(0, 160) + '…' }
            $out += [pscustomobject]@{
                Time = $e.TimeCreated.ToString('MM-dd HH:mm:ss')
                Level = [string]$e.LevelDisplayName
                Source = [string]$e.ProviderName
                Id = [int]$e.Id
                Msg = $msg
            }
        }
    } catch { }
    return $out
}

# ---------------- 应用日志(最近 N 条) ----------------
function Get-DSXAppLog {
    param([int]$Max = 15)
    $out = @()
    try {
        $ev = Get-WinEvent -FilterHashtable @{ LogName = 'Application'; Level = 1,2,3; StartTime = (Get-Date).AddHours(-48) } -MaxEvents ($Max * 2) -ErrorAction SilentlyContinue
        foreach ($e in ($ev | Select-Object -First $Max)) {
            $msg = ''
            try { $msg = ($e.Message -replace '\s+', ' ') } catch { }
            if ($msg.Length -gt 140) { $msg = $msg.Substring(0, 140) + '…' }
            $out += [pscustomobject]@{
                Time = $e.TimeCreated.ToString('MM-dd HH:mm:ss')
                Level = [string]$e.LevelDisplayName
                Source = [string]$e.ProviderName
                Msg = $msg
            }
        }
    } catch { }
    return $out
}

# ---------------- 端口监听 ----------------
function Get-DSXPorts {
    param([int]$Max = 40)
    $out = @()
    try {
        $raw = Get-NetTCPConnection -State Listen -ErrorAction Stop | Sort-Object LocalPort
        foreach ($c in ($raw | Select-Object -First $Max)) {
            $pn = ''
            try {
                $pp = Get-Process -Id $c.OwningProcess -ErrorAction SilentlyContinue
                if ($pp) { $pn = [string]$pp.ProcessName }
            } catch { }
            $out += [pscustomobject]@{
                Port = [int]$c.LocalPort
                Addr = [string]$c.LocalAddress
                Proc = $pn
                Pid = [int]$c.OwningProcess
                Expose = $(if ($c.LocalAddress -in '0.0.0.0','::') { 'ALL' } else { 'LOCAL' })
            }
        }
    } catch { }
    return $out
}

# ---------------- 活动连接 ----------------
function Get-DSXConnections {
    param([int]$Max = 20)
    $out = @()
    try {
        $raw = Get-NetTCPConnection -State Established -ErrorAction Stop
        $grouped = $raw | Group-Object OwningProcess | Sort-Object Count -Descending | Select-Object -First $Max
        foreach ($g in $grouped) {
            $pn = ''
            try {
                $pp = Get-Process -Id ([int]$g.Name) -ErrorAction SilentlyContinue
                if ($pp) { $pn = [string]$pp.ProcessName }
            } catch { }
            $out += [pscustomobject]@{
                Proc = $pn
                Pid = [int]$g.Name
                Count = $g.Count
            }
        }
    } catch { }
    return $out
}

# ---------------- TCP 统计 ----------------
function Get-DSXTcpStats {
    $o = [pscustomobject]@{ Established = 0; Listen = 0; TimeWait = 0; CloseWait = 0; SynSent = 0; Total = 0 }
    try {
        $all = Get-NetTCPConnection -ErrorAction Stop
        $o.Total = @($all).Count
        $o.Established = @($all | Where-Object { $_.State -eq 'Established' }).Count
        $o.Listen = @($all | Where-Object { $_.State -eq 'Listen' }).Count
        $o.TimeWait = @($all | Where-Object { $_.State -eq 'TimeWait' }).Count
        $o.CloseWait = @($all | Where-Object { $_.State -eq 'CloseWait' }).Count
        $o.SynSent = @($all | Where-Object { $_.State -eq 'SynSent' }).Count
    } catch { }
    return $o
}

# ---------------- 系统性能计数器(持久) ----------------
function Get-DSXSysCounters {
    if (-not $script:DSXSysPcDefined) {
        $script:DSXSysPcDefined = $true
        $script:DSXSysPc = [ordered]@{}
        $defs = @(
            @{ Key = 'Handles';    Cat = 'Process'; Cnt = 'Handle Count';      Inst = '_Total' },
            @{ Key = 'Threads';    Cat = 'Process'; Cnt = 'Thread Count';      Inst = '_Total' },
            @{ Key = 'Processes';  Cat = 'System';  Cnt = 'Processes';         Inst = $null },
            @{ Key = 'ThreadsSys'; Cat = 'System';  Cnt = 'Threads';           Inst = $null },
            @{ Key = 'PageFaults'; Cat = 'Memory';  Cnt = 'Pages/sec';         Inst = $null },
            @{ Key = 'CacheBytes'; Cat = 'Memory';  Cnt = 'Cache Bytes';       Inst = $null },
            @{ Key = 'PoolPaged';  Cat = 'Memory';  Cnt = 'Pool Paged Bytes';  Inst = $null },
            @{ Key = 'PoolNonPaged'; Cat = 'Memory'; Cnt = 'Pool Nonpaged Bytes'; Inst = $null },
            @{ Key = 'DiskQueue';  Cat = 'PhysicalDisk'; Cnt = 'Current Disk Queue Length'; Inst = '_Total' },
            @{ Key = 'CtxSwitch';  Cat = 'System';  Cnt = 'Context Switches/sec'; Inst = $null },
            @{ Key = 'SysCalls';   Cat = 'System';  Cnt = 'System Calls/sec';  Inst = $null }
        )
        foreach ($d in $defs) {
            try {
                if ($d.Inst) {
                    $script:DSXSysPc[$d.Key] = New-Object System.Diagnostics.PerformanceCounter($d.Cat, $d.Cnt, $d.Inst, $true)
                } else {
                    $script:DSXSysPc[$d.Key] = New-Object System.Diagnostics.PerformanceCounter($d.Cat, $d.Cnt, $true)
                }
                [void]$script:DSXSysPc[$d.Key].NextValue()
            } catch {
                $script:DSXSysPc[$d.Key] = $null
            }
        }
    }
    $o = [ordered]@{}
    foreach ($k in $script:DSXSysPc.Keys) {
        $pc = $script:DSXSysPc[$k]
        $v = 0.0
        if ($pc) {
            try { $v = [double]$pc.NextValue() } catch { $v = 0.0 }
        }
        $o[$k] = [math]::Round($v, 1)
    }
    return $o
}

# ---------------- 所有进程(带 CPU 增量) ----------------
function Get-DSXProcessList {
    param([int]$Max = 80)
    $now = Get-Date
    $list = New-Object System.Collections.Generic.List[object]
    try {
        $all = Get-Process -ErrorAction SilentlyContinue
        $script:DSXProcesses = @($all).Count
        $prev = $script:DSXProcPrev
        $elapsed = 1.0
        if ($prev -and $prev.Stamp) { $elapsed = ($now - $prev.Stamp).TotalSeconds }
        if ($elapsed -le 0.05) { $elapsed = 1.0 }
        $cur = @{}
        foreach ($p in $all) {
            $key = $p.Id
            $cpuSec = -1.0
            try { $cpuSec = [double]$p.CPU } catch { $cpuSec = -1.0 }
            $cpuPct = 0.0
            if ($prev -and $prev.Data.ContainsKey($key)) {
                $pv = $prev.Data[$key]
                if ($cpuSec -ge 0 -and $pv -ge 0) {
                    $d = $cpuSec - $pv
                    if ($d -gt 0) { $cpuPct = ($d / $elapsed) * 100 }
                    if ($cpuPct -gt 100) { $cpuPct = 100 }
                }
            }
            $cur[$key] = $cpuSec
            $list.Add([pscustomobject]@{
                Name = [string]$p.ProcessName
                Pid = [int]$p.Id
                CpuPct = [math]::Round($cpuPct, 1)
                CpuSec = $cpuSec
                MemMb = [math]::Round(($p.WorkingSet64 / 1MB), 1)
                Threads = $(try { $p.Threads.Count } catch { 0 })
                Handles = $(try { [int]$p.HandleCount } catch { 0 })
            })
        }
        $script:DSXProcPrev = @{ Stamp = $now; Data = $cur }
    } catch { }
    return ,$list.ToArray()
}

# ---------------- 组合: 扩展快照 ----------------
function Get-DSXSnapshot {
    param($Base)
    Initialize-DSXFast
    Receive-DSXSlow
    # 慢初始化(服务/驱动/启动项)要 15+ 秒, 不能阻塞首屏。
    # 由 Start-DSXSlowInBackground 在服务启动后异步完成; 未完成前这些字段返回空。
    if (-not $script:DSXSlowDone) {
        if (-not $script:DSXSlowStarted) { Start-DSXSlowInBackground }
    }

    $script:DSXExtraCycle = [int]$script:DSXExtraCycle + 1
    $now = Get-Date
    $slow = (((Get-Date) - $script:DSXLastSlowFull).TotalSeconds -gt 15)
    $mid  = ($script:DSXExtraCycle % 3 -eq 1) -or (-not $script:DSXExtraMid)

    $x = [ordered]@{}

    # --- 静态系统信息 ---
    $x.system = [ordered]@{
        host = $env:COMPUTERNAME
        user = "$env:USERDOMAIN\$env:USERNAME"
        vendor = [string]$script:DSXManufacturer
        model = [string]$script:DSXModel
        domain = [string]$script:DSXDomain
        osCaption = [string]$script:DSXOsCaption
        osVersion = [string]$script:DSXOsVersion
        osBuild = [string]$script:DSXOsBuild
        osArch = [string]$script:DSXOsArch
        osInstall = [string]$script:DSXOsInstall
        cpuName = [string]$script:DSXCpuName
        cpuVendor = [string]$script:DSXCpuVendor
        cpuArch = [string]$script:DSXCpuArch
        sockets = [int]$script:DSXCpuSockets
        physCores = [int]$script:DSXPhysCores
        logCores = [int]$script:DSXLogCores
        baseClock = [int]$script:DSXBaseClock
        cacheL2 = [double]$script:DSXCacheL2
        cacheL3 = [double]$script:DSXCacheL3
        psVersion = $PSVersionTable.PSVersion.ToString()
        culture = [string](Get-Culture).Name
        psHome = [string]$env:PSModulePath
        uptime = [string]$Base.uptime
        bootTime = [string]$Base.bootTime
        psStart = [string]$script:DSXCpuName
    }

    # --- 显卡静态 ---
    $x.gpus = @($script:DSXGPUs)

    # --- 分区 + 介质 ---
    $vols = @()
    foreach ($v in ($Base.disk.Volumes)) {
        $extra = $null
        if ($script:DSXVolMap.ContainsKey([string]$v.Drive)) { $extra = $script:DSXVolMap[[string]$v.Drive] }
        $vols += [pscustomobject]@{
            Drive = $v.Drive; Label = $v.Label
            TotalGb = $v.TotalGb; FreeGb = $v.FreeGb; UsedGb = $v.UsedGb; Pct = $v.Pct
            Media = $(if ($extra) { $extra.Media } else { '' })
            Health = $(if ($extra) { $extra.Health } else { '' })
            Model = $(if ($extra) { $extra.Model } else { '' })
            Bus = $(if ($extra) { $extra.Bus } else { '' })
        }
    }
    $x.volumes = $vols

    # --- 服务统计 ---
    $svcs = $script:DSXServicesAll
    $run = @($svcs | Where-Object { $_.Status -eq 'Running' }).Count
    $stop = @($svcs | Where-Object { $_.Status -eq 'Stopped' }).Count
    $autoStop = @($svcs | Where-Object { $_.StartType -eq 'Automatic' -and $_.Status -ne 'Running' })
    $x.services = [ordered]@{
        total = $svcs.Count
        running = $run
        stopped = $stop
        autoStopped = @($autoStop | Select-Object -First 20 | ForEach-Object { [pscustomobject]@{ Name = $_.Name; Display = $_.Display } })
        autoStoppedCount = $autoStop.Count
    }

    # --- 驱动统计 ---
    $drvRun = @($script:DSXDrivers | Where-Object { $_.State -eq 'Running' }).Count
    $x.drivers = [ordered]@{
        total = @($script:DSXDrivers).Count
        running = $drvRun
        stopped = @($script:DSXDrivers).Count - $drvRun
    }

    # --- 启动项 ---
    $x.startup = @($script:DSXStartupItems)

    # --- 补丁 ---
    $x.updates = @($script:DSXUpdates)

    # --- 网卡静态 ---
    $x.adapters = @($script:DSXNetAdapters)

    # --- 用户 ---
    $x.users = @($script:DSXUsers)

    # --- 系统计数器(每轮都采, 很便宜) ---
    $x.counters = Get-DSXSysCounters

    # --- 进程/TCP(每 3 轮 ≈ 6 秒) ---
    if ($mid) {
        $procs = Get-DSXProcessList -Max 80
        $script:DSXExtraMid = [pscustomobject]@{
            TopCpu = @($procs | Sort-Object CpuPct -Descending | Select-Object -First 25)
            TopMem = @($procs | Sort-Object MemMb -Descending | Select-Object -First 25)
            All    = @($procs | Sort-Object { $_.MemMb } -Descending | Select-Object -First 80)
            Tcp    = Get-DSXTcpStats
            ConnTop = @(Get-DSXConnections -Max 15)
        }
    }
    $m = $script:DSXExtraMid
    $x.processCount = [int]$script:DSXProcesses
    $x.topCpu = @($m.TopCpu)
    $x.topMem = @($m.TopMem)
    $x.procAll = @($m.All)
    $x.tcp = $m.Tcp
    $x.connTop = @($m.ConnTop)

    # --- 低频(每 15 秒): 端口 / 日志 ---
    if ($slow) {
        $script:DSXPorts = @(Get-DSXPorts -Max 45)
        $script:DSXErrLog = @(Get-DSXErrors -Max 22)
        $script:DSXAppLog = @(Get-DSXAppLog -Max 14)
        $script:DSXLastSlowFull = $now
    }
    $x.ports = @($script:DSXPorts)
    $x.errlog = @($script:DSXErrLog)
    $x.applog = @($script:DSXAppLog)

    return $x
}
