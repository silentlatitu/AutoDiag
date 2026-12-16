# ============================================================
#  AutoDiag Dashboard · 实时采集器
#  轻量快采(默认 2 秒), 只采能快速拿到的指标
#  结果缓存到 state\dashboard_snapshot.json
#  注意: 本文件被 StrictMode 2.0 加载, 所有 $script:* 变量
#        都必须在初始化时显式赋值, 否则读取会直接抛异常
# ============================================================

# 先把所有状态变量显式声明一遍(StrictMode 要求)
$script:DSBaseClock = 0
$script:DSClockPc = $null
$script:DSClockPcDefined = $false
$script:DSTotalMem = 0.0
$script:DSMemAvail = $null
$script:DSMemCommit = $null
$script:DSMemCommitLimit = $null
$script:DSMemCommitDefined = $false
$script:DSOsName = ''
$script:DSCpuName = ''
$script:DSThreads = 0
$script:DSCores = 0
$script:DSCycle = 0
$script:DSMid = $null
$script:DSSlow = $null
$script:DSGpuCache = $null
$script:DSPerfPrev = $null

$script:DS = @{
    LastCpuWall = $null
    LastCpuIdle = $null
    LastNetRecv = @{}
    LastNetSent = @{}
    LastNetStamp = $null
    History     = $null          # 环形缓冲
    HistoryMax  = 240            # 2 秒 * 240 = 8 分钟
    BootTime    = $null
}

function Initialize-DSCollector {
    try {
        $os = Get-CimInstance Win32_OperatingSystem -ErrorAction Stop
        $script:DS.BootTime = [datetime]$os.LastBootUpTime
        $script:DSOsName = [string]$os.Caption
    } catch {
        $script:DS.BootTime = $null
        $script:DSOsName = ''
    }
    # CPU 型号/核心: 只取一次
    $script:DSCpuName = ''
    $script:DSThreads = 0
    $script:DSCores = 0
    try {
        $c = Get-CimInstance Win32_Processor -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($c) {
            if ($c.Name) { $script:DSCpuName = [string]$c.Name }
            if ($c.NumberOfLogicalProcessors) { $script:DSThreads = [int]$c.NumberOfLogicalProcessors }
            if ($c.NumberOfCores) { $script:DSCores = [int]$c.NumberOfCores }
        }
    } catch { }
    $script:DSCycle = 0
    $script:DSMid = $null
    $script:DSSlow = $null
    $script:DSGpuCache = $null
    $script:DSPerfPrev = $null
    $script:DS.History = [ordered]@{
        cpu  = [System.Collections.Generic.List[double]]::new()
        mem  = [System.Collections.Generic.List[double]]::new()
        disk = [System.Collections.Generic.List[double]]::new()
        netD = [System.Collections.Generic.List[double]]::new()
        netU = [System.Collections.Generic.List[double]]::new()
        gpuT = [System.Collections.Generic.List[double]]::new()
        time = [System.Collections.Generic.List[string]]::new()
    }
    # 预热 CPU / 网络基线
    $null = Get-DSCpuUsage
    $null = Get-DSNetThroughput
}

# ---------- CPU ----------
function Get-DSCpuUsage {
    $cpuTotal = $null
    $cpuIdle = $null
    try {
        $t = (Get-CimInstance Win32_PerfRawData_PerfOS_Processor -ErrorAction Stop | Where-Object { $_.Name -eq '_Total' })
        if ($t) { $cpuTotal = [double]$t.PercentProcessorTime; $cpuIdle = [double]$t.PercentIdleTime }
    } catch { }
    if ($null -eq $cpuTotal) {
        try {
            $pc = New-Object System.Diagnostics.PerformanceCounter('Processor', '% Processor Time', '_Total', $true)
            [void]$pc.NextValue()
            $v = $pc.NextValue()
            $pc.Dispose()
            return [math]::Round($v, 1)
        } catch { return 0 }
    }
    if ($null -eq $script:DS.LastCpuWall) {
        $script:DS.LastCpuWall = $cpuTotal; $script:DS.LastCpuIdle = $cpuIdle
        return 0
    }
    $dTotal = $cpuTotal - $script:DS.LastCpuWall
    $dIdle = $cpuIdle - $script:DS.LastCpuIdle
    $script:DS.LastCpuWall = $cpuTotal; $script:DS.LastCpuIdle = $cpuIdle
    if ($dTotal -le 0) { return 0 }
    $usage = (1 - ($dIdle / $dTotal)) * 100
    if ($usage -lt 0) { $usage = 0 }
    if ($usage -gt 100) { $usage = 100 }
    return [math]::Round($usage, 1)
}

# ---------- CPU 频率 (持久计数器) ----------
function Get-DSCpuClock {
    # 基准频率: 只取一次, 独立 try
    if (-not $script:DSBaseClock -or $script:DSBaseClock -le 0) {
        $b = 0
        try {
            $c = Get-CimInstance Win32_Processor -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($c -and $c.MaxClockSpeed) { $b = [int]$c.MaxClockSpeed }
        } catch { }
        if ($b -le 0) { $b = 2000 }
        $script:DSBaseClock = $b
    }
    if (-not $script:DSClockPcDefined) {
        $script:DSClockPcDefined = $true
        try {
            $script:DSClockPc = New-Object System.Diagnostics.PerformanceCounter('Processor Information', '% Processor Performance', '_Total', $true)
            [void]$script:DSClockPc.NextValue()
        } catch { $script:DSClockPc = $null }
    }
    $p = 100.0
    try {
        if ($script:DSClockPc) {
            $p = [double]$script:DSClockPc.NextValue()
            if ($p -le 0) { $p = 100 }
        }
    } catch { $p = 100 }
    $base = [int]$script:DSBaseClock
    return [pscustomobject]@{ Percent = [math]::Round($p, 0); Mhz = [int]($base * $p / 100); Base = $base }
}

# ---------- 内存 (全部走性能计数器, 快) ----------
function Get-DSMemory {
    $totalBytes = 0.0; $freeBytes = 0.0; $commit = 0.0; $commitLimit = 0.0

    # 总内存: 只取一次, 单独 try 避免连带失败
    if (-not $script:DSTotalMem -or $script:DSTotalMem -le 0) {
        $t = 0.0
        try {
            $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue
            if ($cs -and $cs.TotalPhysicalMemory) { $t = [double]$cs.TotalPhysicalMemory }
        } catch { }
        if ($t -le 0) {
            try {
                $osT = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
                if ($osT) { $t = [double]$osT.TotalVisibleMemorySize * 1KB }
            } catch { }
        }
        $script:DSTotalMem = $t
    }
    $totalBytes = [double]$script:DSTotalMem

    # 可用内存: 性能计数器(快), 失败回落 CIM
    $availMB = -1.0
    try {
        if (-not $script:DSMemAvail) {
            $script:DSMemAvail = New-Object System.Diagnostics.PerformanceCounter('Memory', 'Available MBytes', $true)
            [void]$script:DSMemAvail.NextValue()
        }
        $availMB = [double]$script:DSMemAvail.NextValue()
    } catch {
        $script:DSMemAvail = $null
    }
    if ($availMB -ge 0) {
        $freeBytes = $availMB * 1MB
    } else {
        try {
            $osF = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
            if ($osF) {
                if ($totalBytes -le 0) { $totalBytes = [double]$osF.TotalVisibleMemorySize * 1KB }
                $freeBytes = [double]$osF.FreePhysicalMemory * 1KB
            }
        } catch { }
    }

    # 提交内存
    try {
        if (-not $script:DSMemCommitDefined) {
            $script:DSMemCommitDefined = $true
            try { $script:DSMemCommit = New-Object System.Diagnostics.PerformanceCounter('Memory', 'Committed Bytes', $true) } catch { $script:DSMemCommit = $null }
            try { $script:DSMemCommitLimit = New-Object System.Diagnostics.PerformanceCounter('Memory', 'Commit Limit', $true) } catch { $script:DSMemCommitLimit = $null }
        }
        if ($script:DSMemCommit) { $commit = [double]$script:DSMemCommit.NextValue() }
        if ($script:DSMemCommitLimit) { $commitLimit = [double]$script:DSMemCommitLimit.NextValue() }
    } catch { }

    $used = $totalBytes - $freeBytes
    if ($used -lt 0) { $used = 0 }
    $pct = if ($totalBytes -gt 0) { [math]::Round($used / $totalBytes * 100, 1) } else { 0 }
    return [pscustomobject]@{
        TotalGb = [math]::Round($totalBytes / 1GB, 2)
        UsedGb = [math]::Round($used / 1GB, 2)
        FreeGb = [math]::Round($freeBytes / 1GB, 2)
        Pct = $pct
        CommitGb = [math]::Round($commit / 1GB, 2)
        CommitLimitGb = [math]::Round($commitLimit / 1GB, 2)
    }
}

# ---------- 磁盘 ----------
function Get-DSDisk {
    $vols = @()
    try {
        $raw = Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' -ErrorAction Stop
        foreach ($v in $raw) {
            $size = 0.0; $free = 0.0
            try { if ($v.Size) { $size = [double]$v.Size } } catch { }
            try { if ($v.FreeSpace) { $free = [double]$v.FreeSpace } } catch { }
            $used = $size - $free
            $vols += [pscustomobject]@{
                Drive = [string]$v.DeviceID
                Label = [string]$v.VolumeName
                TotalGb = [math]::Round($size / 1GB, 1)
                FreeGb = [math]::Round($free / 1GB, 1)
                UsedGb = [math]::Round($used / 1GB, 1)
                Pct = if ($size -gt 0) { [math]::Round($used / $size * 100, 1) } else { 0 }
            }
        }
    } catch { }

    # 活动时间 / 读写速率: 用 CIM 计数器的两次采样, 不再额外 Sleep
    $busy = 0; $readMB = 0; $writeMB = 0
    if ($script:DSPerfPrev -and $script:DSPerfPrev['stamp']) {
        try {
            $cur = Get-CimInstance Win32_PerfRawData_PerfDisk_PhysicalDisk -ErrorAction Stop | Where-Object { $_.Name -eq '_Total' }
            $prev = $script:DSPerfPrev['disk']
            $dt = ((Get-Date) - $script:DSPerfPrev['stamp']).TotalSeconds
            if ($cur -and $prev -and $dt -gt 0) {
                $dIdle = [double]$cur.PercentIdleTime - [double]$prev.PercentIdleTime
                $dTotal = [double]$cur.PercentDiskTime - [double]$prev.PercentDiskTime
                $dFreq = [double]$cur.Frequency_PerfTime
                if ($dFreq -gt 0) {
                    $busyPct = (1 - ($dIdle / ($dt * $dFreq))) * 100
                    if ($busyPct -lt 0) { $busyPct = 0 }
                    if ($busyPct -gt 100) { $busyPct = 100 }
                    $busy = [math]::Round($busyPct, 1)
                }
                $dRead = [double]$cur.DiskReadBytesPerSec - [double]$prev.DiskReadBytesPerSec
                $dWrite = [double]$cur.DiskWriteBytesPerSec - [double]$prev.DiskWriteBytesPerSec
                $readMB = [math]::Round(($dRead / $dt) / 1MB, 2)
                $writeMB = [math]::Round(($dWrite / $dt) / 1MB, 2)
            }
            $script:DSPerfPrev['disk'] = $cur
            $script:DSPerfPrev['stamp'] = Get-Date
        } catch { }
    } else {
        try {
            $cur = Get-CimInstance Win32_PerfRawData_PerfDisk_PhysicalDisk -ErrorAction Stop | Where-Object { $_.Name -eq '_Total' }
            if (-not $script:DSPerfPrev) { $script:DSPerfPrev = @{} }
            $script:DSPerfPrev['disk'] = $cur
            $script:DSPerfPrev['stamp'] = Get-Date
        } catch { }
    }

    return [pscustomobject]@{ Volumes = $vols; BusyPct = $busy; ReadMBps = [math]::Max(0, $readMB); WriteMBps = [math]::Max(0, $writeMB) }
}

# ---------- 网络 ----------
function Get-DSNetThroughput {
    $now = Get-Date
    $recvRate = 0.0; $sendRate = 0.0
    $ifaces = @()
    try {
        $stats = Get-NetAdapterStatistics -ErrorAction Stop
        foreach ($s in $stats) {
            $n = [string]$s.Name
            $r = [double]$s.ReceivedBytes
            $t = [double]$s.SentBytes
            if ($script:DS.LastNetRecv.ContainsKey($n) -and $script:DS.LastNetStamp) {
                $dt = ($now - $script:DS.LastNetStamp).TotalSeconds
                if ($dt -gt 0) {
                    $dr = $r - $script:DS.LastNetRecv[$n]
                    $ds = $t - $script:DS.LastNetSent[$n]
                    if ($dr -ge 0) { $recvRate += ($dr / $dt) }
                    if ($ds -ge 0) { $sendRate += ($ds / $dt) }
                }
            }
            $script:DS.LastNetRecv[$n] = $r
            $script:DS.LastNetSent[$n] = $t
            $ifaces += [pscustomobject]@{
                Name = $n
                RecvMBps = [math]::Round($r / 1MB, 1)
                SendMBps = [math]::Round($t / 1MB, 1)
                Status = [string]$s.InterfaceDescription
            }
        }
        $script:DS.LastNetStamp = $now
    } catch { }
    return [pscustomobject]@{
        DownMBps = [math]::Round($recvRate / 1MB, 2)
        UpMBps = [math]::Round($sendRate / 1MB, 2)
        DownKBps = [math]::Round($recvRate / 1KB, 1)
        UpKBps = [math]::Round($sendRate / 1KB, 1)
        Interfaces = $ifaces
    }
}

# ---------- GPU ----------
function Get-DSGPU {
    $o = [pscustomobject]@{
        Available = $false; Name = ''; Temp = $null; Fan = $null
        Util = $null; MemUsedMb = $null; MemTotalMb = $null
        CoreClock = $null; PowerW = $null; PowerLimit = $null
    }
    # nvidia-smi 有启动开销: 缓存 5 秒, 期间复用上次结果
    $now = Get-Date
    $fresh = $true
    if ($script:DSGpuCache -and $script:DSGpuCache.Stamp) {
        if (($now - $script:DSGpuCache.Stamp).TotalSeconds -lt 5) {
            $fresh = $false
            $o = $script:DSGpuCache.Data
        }
    }
    if ($fresh) {
        $smi = 'C:\Program Files\NVIDIA Corporation\NVSMI\nvidia-smi.exe'
        if (Test-Path -LiteralPath $smi) {
            $r = Invoke-ADNative -FilePath $smi `
                -Arguments @('--query-gpu=name,temperature.gpu,fan.speed,utilization.gpu,memory.used,memory.total,clocks.gr,power.draw,power.limit','--format=csv,noheader,nounits') `
                -TimeoutMs 4000
            if ($r.Ok -and $r.Out.Trim()) {
                $f = $r.Out.Trim().Split("`n")[0].Split(',') | ForEach-Object { $_.Trim() }
                if ($f.Count -ge 9) {
                    $o.Available = $true
                    $o.Name = $f[0]
                    $o.Temp = $f[1]; $o.Fan = $f[2]; $o.Util = $f[3]
                    $o.MemUsedMb = $f[4]; $o.MemTotalMb = $f[5]
                    $o.CoreClock = $f[6]; $o.PowerW = $f[7]; $o.PowerLimit = $f[8]
                }
            }
        }
        if (-not $o.Available) {
            try {
                # 优先挑独立显卡, 避开虚拟显示器/基本显示适配器
                $gpus = Get-CimInstance Win32_VideoController -ErrorAction Stop
                $best = $null
                foreach ($g in $gpus) {
                    $n = [string]$g.Name
                    if ($n -match '(?i)Virtual|Basic Display|Remote|GameViewer|Parsec|Idd') { continue }
                    if ($n -match '(?i)NVIDIA|AMD|Radeon|Arc') { $best = $g; break }
                    if (-not $best) { $best = $g }
                }
                if ($best) { $o.Name = [string]$best.Name }
            } catch { }
        }
        $script:DSGpuCache = @{ Stamp = $now; Data = $o }
    }
    return $o
}

# ---------- 温度 ----------
function Get-DSTemp {
    $list = @()
    try {
        $tz = Get-CimInstance -Namespace 'root/wmi' -ClassName MSAcpi_ThermalZoneTemperature -ErrorAction Stop
        foreach ($z in $tz) {
            $c = [math]::Round(($z.CurrentTemperature / 10) - 273.15, 1)
            if ($c -gt -50 -and $c -lt 150) { $list += [pscustomobject]@{ Name = [string]$z.InstanceName; Value = $c } }
        }
    } catch { }
    foreach ($ns in 'root\LibreHardwareMonitor','root\OpenHardwareMonitor') {
        try {
            $s = Get-CimInstance -Namespace $ns -ClassName Sensor -ErrorAction Stop |
                 Where-Object { $_.SensorType -eq 'Temperature' }
            foreach ($x in $s) { $list += [pscustomobject]@{ Name = [string]$x.Name; Value = [math]::Round([double]$x.Value, 1) } }
        } catch { }
    }
    return $list
}

# ---------- 电池 ----------
function Get-DSBattery {
    try {
        $b = Get-CimInstance Win32_Battery -ErrorAction Stop | Select-Object -First 1
        if (-not $b) { return $null }
        $state = switch ($b.BatteryStatus) {
            1 { '放电中' } 2 { '已接电源' } 3 { '已充满' } 4 { '电量低' } 5 { '临界' }
            6 { '充电中' } 7 { '充电中' } 8 { '充电中' } 9 { '充电中' } default { '未知' }
        }
        return [pscustomobject]@{
            Pct = [int]$b.EstimatedChargeRemaining
            State = $state
            OnAC = ($b.BatteryStatus -in 2,3,6,7,8,9)
            RunMin = [int]$b.EstimatedRunTime
        }
    } catch { return $null }
}

# ---------- 进程 ----------
function Get-DSTopProcess {
    param([int]$Top = 12)
    $out = @{ byMem = @(); byCpu = @(); total = 0 }
    try {
        $all = Get-Process -ErrorAction SilentlyContinue
        $out.total = @($all).Count
        $out.byMem = @($all | Sort-Object WorkingSet64 -Descending | Select-Object -First $Top | ForEach-Object {
            [pscustomobject]@{
                Name = [string]$_.ProcessName
                Pid = [int]$_.Id
                MemMb = [math]::Round($_.WorkingSet64 / 1MB, 1)
            }
        })
        # CPU 只在有权限时可用
        $cpuOk = @()
        foreach ($p in $all) {
            try {
                $c = $null
                if ($null -ne $p.CPU) { $c = [double]$p.CPU }
                if ($null -ne $c -and $c -ge 0) {
                    $cpuOk += [pscustomobject]@{ Name = [string]$p.ProcessName; Pid = [int]$p.Id; CpuSec = $c }
                }
            } catch { }
        }
        $out.byCpu = @($cpuOk | Sort-Object CpuSec -Descending | Select-Object -First $Top | ForEach-Object {
            [pscustomobject]@{
                Name = $_.Name
                Pid = $_.Pid
                CpuMin = [math]::Round($_.CpuSec / 60, 1)
            }
        })
    } catch { }
    return $out
}

# ---------- 关键服务/软件 ----------
function Get-DSCritical {
    $procs = @{}
    try {
        Get-Process -ErrorAction SilentlyContinue | ForEach-Object {
            $procs[$_.ProcessName.ToLower()] = $true
        }
    } catch { }
    $watch = @(
        @{ Key = 'HipsDaemon'; Name = '火绒主控'; Critical = $true }
        @{ Key = 'HipsTray';   Name = '火绒托盘'; Critical = $false }
        @{ Key = 'explorer';   Name = '桌面';     Critical = $true }
        @{ Key = 'dwm';        Name = '桌面合成'; Critical = $false }
        @{ Key = 'lsass';      Name = '安全认证'; Critical = $true }
        @{ Key = 'svchost';    Name = '服务宿主'; Critical = $false }
    )
    $items = @()
    foreach ($w in $watch) {
        $on = $procs.ContainsKey($w.Key.ToLower())
        $items += [pscustomobject]@{ Name = $w.Name; Running = $on; Critical = $w.Critical }
    }
    # 服务
    $svc = @()
    foreach ($sn in 'SysMain','HipsDaemon','EventLog','Dhcp','Dnscache') {
        try {
            $s = Get-Service -Name $sn -ErrorAction SilentlyContinue
            if ($s) { $svc += [pscustomobject]@{ Name = $sn; Running = ($s.Status -eq 'Running'); Status = [string]$s.Status } }
        } catch { }
    }
    return [pscustomobject]@{ Processes = $items; Services = $svc }
}

# ---------- 网络状态 ----------
function Get-DSNetStatus {
    $gw = ''
    $active = 0
    try {
        $cfg = Get-CimInstance Win32_NetworkAdapterConfiguration -ErrorAction Stop | Where-Object { $_.IPEnabled }
        $active = @($cfg).Count
        foreach ($c in $cfg) { if ($c.DefaultIPGateway) { $gw = [string]$c.DefaultIPGateway[0]; break } }
    } catch { }
    # 延迟 + 丢包 (短测, 4 包)
    $latency = $null; $loss = $null
    $target = if ($gw) { $gw } else { '223.5.5.5' }
    try {
        $ping = New-Object System.Net.NetworkInformation.Ping
        $sent = 0; $recv = 0; $times = @()
        for ($i = 0; $i -lt 4; $i++) {
            try {
                $r = $ping.Send($target, 800)
                $sent++
                if ($r.Status -eq 'Success') { $recv++; $times += $r.RoundtripTime }
            } catch { $sent++ }
        }
        $ping.Dispose()
        if ($sent -gt 0) { $loss = [math]::Round((1 - $recv / $sent) * 100, 0) }
        if ($times.Count -gt 0) { $latency = [math]::Round(($times | Measure-Object -Average).Average, 0) }
    } catch { }

    # TCP 连接数
    $tcpEst = 0
    try { $tcpEst = @(Get-NetTCPConnection -State Established -ErrorAction SilentlyContinue).Count } catch { }
    $listen = 0
    try { $listen = @(Get-NetTCPConnection -State Listen -ErrorAction SilentlyContinue).Count } catch { }

    return [pscustomobject]@{
        Gateway = $gw; ActiveAdapters = $active
        LatencyMs = $latency; LossPct = $loss
        TcpEstablished = $tcpEst; ListenPorts = $listen
        PingTarget = $target
    }
}

# ---------- 汇总快照 ----------
function Get-DSSnapshot {
    param([switch]$FastOnly)
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $now = Get-Date

    # 快采: 每轮都采
    $cpu = Get-DSCpuUsage
    $mem = Get-DSMemory
    $clock = Get-DSCpuClock

    # 中频(每 2 轮): 磁盘 / 网络 / GPU
    $script:DSCycle = [int]$script:DSCycle + 1
    $doMid = ($script:DSCycle % 2 -eq 1) -or (-not $script:DSMid)
    if ($doMid) {
        $script:DSMid = [pscustomobject]@{
            Disk = Get-DSDisk
            Net = Get-DSNetThroughput
            Gpu = Get-DSGPU
        }
    }
    $disk = $script:DSMid.Disk
    $net = $script:DSMid.Net
    $gpu = $script:DSMid.Gpu

    # 低频(每 10 轮 ≈ 20 秒): 进程 / 温度 / 服务 / 网络探测
    $doSlow = ($script:DSCycle % 10 -eq 1) -or (-not $script:DSSlow)
    if ($doSlow) {
        $script:DSSlow = [pscustomobject]@{
            Temp = @(Get-DSTemp)
            Battery = Get-DSBattery
            NetStatus = Get-DSNetStatus
            Top = Get-DSTopProcess
            Critical = Get-DSCritical
        }
    }
    $slow = $script:DSSlow
    $history = $script:DS.History
    if ($history) {
        $history.cpu.Add($cpu); $history.mem.Add($mem.Pct); $history.disk.Add($disk.BusyPct)
        $history.netD.Add($net.DownKBps); $history.netU.Add($net.UpKBps)
        $gv = 0
        try { if ($gpu.Temp -match '^\d+') { $gv = [double]$gpu.Temp } } catch { }
        $history.gpuT.Add($gv)
        $history.time.Add($now.ToString('HH:mm:ss'))
        foreach ($k in 'cpu','mem','disk','netD','netU','gpuT','time') {
            while ($history[$k].Count -gt $script:DS.HistoryMax) { $history[$k].RemoveAt(0) }
        }
    }

    $uptime = $null
    $bootText = $null
    if ($script:DS.BootTime) {
        $span = $now - $script:DS.BootTime
        $uptime = [string]::Format('{0}天 {1:00}:{2:00}:{3:00}', $span.Days, $span.Hours, $span.Minutes, $span.Seconds)
        $bootText = $script:DS.BootTime.ToString('yyyy-MM-dd HH:mm:ss')
    }

    $snap = [ordered]@{
        ts = $now.ToString('yyyy-MM-dd HH:mm:ss')
        epoch = [int64](([datetimeoffset]$now).ToUnixTimeSeconds())
        collectMs = 0
        cycle = $script:DSCycle
        host = $env:COMPUTERNAME
        os = [string]$script:DSOsName
        uptime = $uptime
        bootTime = $bootText
        cpu = [ordered]@{
            usage = $cpu; clock = $clock.Mhz; clockPct = $clock.Percent; base = $clock.Base
            name = [string]$script:DSCpuName
            threads = [int]$script:DSThreads
            cores = [int]$script:DSCores
        }
        mem = $mem
        disk = $disk
        net = $net
        gpu = $gpu
        temp = @($slow.Temp)
        battery = $slow.Battery
        netStatus = $slow.NetStatus
        top = $slow.Top
        critical = $slow.Critical
        history = [ordered]@{
            time = @($history.time)
            cpu = @($history.cpu)
            mem = @($history.mem)
            disk = @($history.disk)
            netD = @($history.netD)
            netU = @($history.netU)
            gpuT = @($history.gpuT)
        }
    }
    $sw.Stop()
    $snap.collectMs = [int]$sw.ElapsedMilliseconds

    # 追加扩展指标(指挥中心大屏需要的信息量)
    try {
        if (Get-Command Get-DSXSnapshot -ErrorAction SilentlyContinue) {
            $extra = Get-DSXSnapshot -Base $snap
            foreach ($k in @($extra.Keys)) { $snap[$k] = $extra[$k] }
        }
    } catch {
        $snap['extraError'] = $_.Exception.Message
    }

    # 追加深度指标(任务管理器看不到的)
    try {
        if (Get-Command Get-DPDeepSnapshot -ErrorAction SilentlyContinue) {
            $deep = Get-DPDeepSnapshot
            foreach ($k in @($deep.Keys)) { $snap[$k] = $deep[$k] }
        }
    } catch {
        $snap['deepError'] = $_.Exception.Message
    }

    return $snap
}

function Save-DSSnapshot {
    param($Snap, [string]$Path)
    try {
        $dir = Split-Path -Parent $Path
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        $json = $Snap | ConvertTo-Json -Depth 8 -Compress
        [System.IO.File]::WriteAllText($Path, $json, (New-Object System.Text.UTF8Encoding($false)))
        return $true
    } catch { return $false }
}

function Read-DSSnapshot {
    param([string]$Path)
    try {
        if (-not (Test-Path -LiteralPath $Path)) { return $null }
        $raw = [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8)
        if (-not $raw) { return $null }
        return ($raw | ConvertFrom-Json)
    } catch { return $null }
}
