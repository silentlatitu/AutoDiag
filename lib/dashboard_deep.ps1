# ============================================================
#  AutoDiag · 深度指标采集（任务管理器看不到的那些）
#  纯 PowerShell 5.1 / 无第三方依赖 / StrictMode 2.0 安全
# ============================================================

# ---------------- 状态声明 ----------------
$script:DPPrev      = $null
$script:DPHandleSnap = @{}
$script:DPHandleAlert = @()
$script:DPCache     = $null
$script:DPCacheTime = [datetime]::MinValue
$script:DPLastSlow  = [datetime]::MinValue
$script:DPDiskPrev  = $null
$script:DPCpuPrev   = $null
$script:DPSlowData  = $null
$script:DPLastFull  = [datetime]::MinValue
$script:DPCycle     = 0
$script:DPMid       = $null
$script:DPTcpCache  = $null
$script:DPThreadCache = $null
$script:DPTaskCache = $null
$script:DPUpdateCache = $null
$script:DPBgStarted = $false
$script:DPBgJob = $null

# ---------------- 内存深度 ----------------
function Get-DPMemoryDeep {
    $o = [ordered]@{
        CommitGb = 0; CommitLimitGb = 0; CommitPct = 0
        PoolPagedMb = 0; PoolNonPagedMb = 0
        CacheMb = 0; StandbyMb = 0; ModifiedMb = 0
        FreeZeroMb = 0; PageFaultsPerSec = 0
        SystemCacheMb = 0; DemandZeroMb = 0
    }
    try {
        $m = Get-CimInstance Win32_PerfFormattedData_PerfOS_Memory -ErrorAction Stop
        if ($m) {
            $o.CommitGb = [math]::Round(([double]$m.CommittedBytes) / 1GB, 2)
            $o.CommitLimitGb = [math]::Round(([double]$m.CommitLimit) / 1GB, 2)
            if ($o.CommitLimitGb -gt 0) {
                $o.CommitPct = [math]::Round($o.CommitGb / $o.CommitLimitGb * 100, 1)
            }
            $o.PoolPagedMb = [math]::Round(([double]$m.PoolPagedBytes) / 1MB, 1)
            $o.PoolNonPagedMb = [math]::Round(([double]$m.PoolNonpagedBytes) / 1MB, 1)
            $o.CacheMb = [math]::Round(([double]$m.CacheBytes) / 1MB, 1)
            $o.StandbyMb = [math]::Round(([double]$m.StandbyCacheNormalPriorityBytes) / 1MB, 1)
            $o.ModifiedMb = [math]::Round(([double]$m.ModifiedPageListBytes) / 1MB, 1)
            $o.FreeZeroMb = [math]::Round(([double]$m.FreeAndZeroPageListBytes) / 1MB, 1)
            $o.PageFaultsPerSec = [int]$m.PagesPerSec
            $o.SystemCacheMb = [math]::Round(([double]$m.SystemCacheResidentBytes) / 1MB, 1)
            $o.DemandZeroMb = [math]::Round(([double]$m.DemandZeroFaultsPerSec), 0)
        }
    } catch { }
    return $o
}

# ---------------- CPU 深度 ----------------
function Get-DPCpuDeep {
    $o = [ordered]@{
        IdlePct = 0; UserPct = 0; PrivPct = 0; IntPct = 0; DpcPct = 0
        FreqPct = 0; FreqMhz = 0; QueueLen = 0
        CoreFreq = @()
        CtxSwitch = 0; SysCalls = 0
    }
    try {
        $c = Get-CimInstance Win32_PerfFormattedData_Counters_ProcessorInformation -ErrorAction Stop | Where-Object { $_.Name -eq '_Total' }
        if ($c) {
            $o.IdlePct = [int]$c.PercentIdleTime
            $o.UserPct = [int]$c.PercentUserTime
            $o.PrivPct = [int]$c.PercentPrivilegedTime
            $o.IntPct = [int]$c.PercentInterruptTime
            $o.DpcPct = [int]$c.PercentDPCTime
            $o.FreqPct = [int]$c.PercentofMaximumFrequency
            $o.FreqMhz = [int]$c.ProcessorFrequency
        }
        # 每核频率占比
        $cores = Get-CimInstance Win32_PerfFormattedData_Counters_ProcessorInformation -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -match ',\d+$' } | Sort-Object Name
        $arr = @()
        foreach ($x in $cores) { $arr += [int]$x.PercentofMaximumFrequency }
        $o.CoreFreq = $arr
    } catch { }
    try {
        $s = Get-CimInstance Win32_PerfFormattedData_PerfOS_System -ErrorAction Stop
        if ($s) {
            $o.CtxSwitch = [int64]$s.ContextSwitchesPerSec
            $o.SysCalls = [int64]$s.SystemCallsPerSec
            $o.QueueLen = [int]$s.ProcessorQueueLength
        }
    } catch { }
    return $o
}

# ---------------- 磁盘深度 ----------------
function Get-DPDiskDeep {
    $o = [ordered]@{
        QueueLength = 0; LatencyMs = 0; ReadPct = 0; WritePct = 0
        PerDisk = @()
    }
    try {
        $d = Get-CimInstance Win32_PerfFormattedData_PerfDisk_PhysicalDisk -ErrorAction Stop | Where-Object { $_.Name -eq '_Total' }
        if ($d) {
            $o.QueueLength = [int]$d.CurrentDiskQueueLength
            $lat = 0.0
            try { $lat = [double]$d.AvgDiskSecPerTransfer * 1000 } catch { $lat = 0 }
            $o.LatencyMs = [math]::Round($lat, 2)
            $o.ReadPct = [int]$d.PercentDiskReadTime
            $o.WritePct = [int]$d.PercentDiskWriteTime
        }
        $logical = Get-CimInstance Win32_PerfFormattedData_PerfDisk_LogicalDisk -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -match '^[A-Z]:' } | Sort-Object Name
        $arr = @()
        foreach ($x in $logical) {
            $l = 0.0
            try { $l = [double]$x.AvgDiskSecPerTransfer * 1000 } catch { $l = 0 }
            $arr += [pscustomobject]@{
                Drive = [string]$x.Name
                LatencyMs = [math]::Round($l, 2)
                ReadKB = [math]::Round(([double]$x.DiskReadBytesPerSec) / 1KB, 0)
                WriteKB = [math]::Round(([double]$x.DiskWriteBytesPerSec) / 1KB, 0)
                Queue = [int]$x.CurrentDiskQueueLength
                FreeMB = [math]::Round(([double]$x.FreeMegabytes), 0)
            }
        }
        $o.PerDisk = $arr
    } catch { }
    return $o
}

# ---------------- 内核对象 ----------------
function Get-DPKernelObjects {
    $o = [ordered]@{ Events = 0; Mutexes = 0; Sections = 0; Semaphores = 0 }
    try {
        $k = Get-CimInstance Win32_PerfFormattedData_PerfOS_Objects -ErrorAction Stop
        if ($k) {
            $o.Events = [int64]$k.Events
            $o.Mutexes = [int64]$k.Mutexes
            $o.Sections = [int64]$k.Sections
            $o.Semaphores = [int64]$k.Semaphores
        }
    } catch { }
    return $o
}

# ---------------- 线程与等待 ----------------
# 注意: Win32_PerfFormattedData_PerfProc_Thread 在 3000+ 线程的机器上要 10+ 秒,
#       会导致首屏卡死。这里改用轻量的"进程级线程数聚合", 等待原因不再取。
function Get-DPThreadStats {
    $o = [ordered]@{ Total = 0; States = @(); Waits = @() }
    try {
        $procThreads = Get-Process -ErrorAction SilentlyContinue | ForEach-Object {
            $t = 0
            try { $t = $_.Threads.Count } catch { $t = 0 }
            [pscustomobject]@{ Name = [string]$_.ProcessName; Threads = $t }
        }
        $o.Total = ($procThreads | Measure-Object -Property Threads -Sum).Sum
        if (-not $o.Total) { $o.Total = 0 }
        # 按进程线程数 TOP 6, 作为"线程大户"
        $o.States = @($procThreads | Sort-Object Threads -Descending | Select-Object -First 6 |
            ForEach-Object { [pscustomobject]@{ Name = $_.Name; Count = [int]$_.Threads } })
    } catch { }
    return $o
}

# ---------------- 每进程 IO ----------------
function Get-DPProcessIO {
    $o = @()
    try {
        $p = Get-CimInstance Win32_PerfFormattedData_PerfProc_Process -ErrorAction Stop |
            Where-Object { $_.Name -ne '_Total' -and $_.Name -ne 'Idle' }
        $grouped = @{}
        foreach ($x in $p) {
            $nm = [string]$x.Name
            if ($nm -match '^(.*)#\d+$') { $nm = $Matches[1] }
            $rk = [double]$x.IOReadBytesPerSec
            $wk = [double]$x.IOWriteBytesPerSec
            if (-not $grouped.ContainsKey($nm)) { $grouped[$nm] = @{ R = 0.0; W = 0.0; O = 0.0 } }
            $grouped[$nm].R += $rk
            $grouped[$nm].W += $wk
            try { $grouped[$nm].O += ([double]$x.IOOtherBytesPerSec) } catch { }
        }
        $list = @()
        foreach ($k in $grouped.Keys) {
            $v = $grouped[$k]
            if (($v.R + $v.W) -lt 1024) { continue }
            $list += [pscustomobject]@{
                Name = $k
                ReadKB = [math]::Round($v.R / 1KB, 1)
                WriteKB = [math]::Round($v.W / 1KB, 1)
                TotalKB = [math]::Round(($v.R + $v.W) / 1KB, 1)
            }
        }
        $o = @($list | Sort-Object TotalKB -Descending | Select-Object -First 12)
    } catch { }
    return $o
}

# ---------------- 句柄泄漏检测 ----------------
function Get-DPHandleLeak {
    $now = Get-Date
    $cur = @{}
    $rows = @()
    try {
        $ps = Get-Process -ErrorAction SilentlyContinue
        foreach ($p in $ps) {
            $hc = 0
            try { $hc = [int]$p.HandleCount } catch { $hc = 0 }
            $cur[$p.Id] = $hc
            if ($hc -gt 0) {
                $prevVal = -1
                if ($script:DPHandleSnap.ContainsKey($p.Id)) { $prevVal = $script:DPHandleSnap[$p.Id].Count }
                $delta = 0
                if ($prevVal -ge 0) { $delta = $hc - $prevVal }
                $rows += [pscustomobject]@{
                    Name = [string]$p.ProcessName
                    Pid = [int]$p.Id
                    Handles = $hc
                    Delta = $delta
                    Threads = $(try { $p.Threads.Count } catch { 0 })
                }
            }
        }
        # 保存快照
        $snap = @{}
        foreach ($k in $cur.Keys) {
            $d = 0
            if ($script:DPHandleSnap.ContainsKey($k)) { $d = $script:DPHandleSnap[$k].Delta }
            $snap[$k] = @{ Count = $cur[$k]; Delta = $d }
        }
        $script:DPHandleSnap = $snap
    } catch { }

    # 增量榜 + 绝对榜
    $byDelta = @($rows | Where-Object { $_.Delta -gt 20 } | Sort-Object Delta -Descending | Select-Object -First 8)
    $byCount = @($rows | Sort-Object Handles -Descending | Select-Object -First 10)
    return [pscustomobject]@{ ByDelta = $byDelta; ByCount = $byCount }
}

# ---------------- TCP 状态分布 ----------------
function Get-DPTcpState {
    $o = [ordered]@{ States = @(); Connections = @() }
    try {
        $all = Get-NetTCPConnection -ErrorAction Stop
        $g = $all | Group-Object State | Sort-Object Count -Descending
        $arr = @()
        foreach ($x in $g) { $arr += [pscustomobject]@{ Name = [string]$x.Name; Count = $x.Count } }
        $o.States = $arr

        # 远程连接 TOP(按远端地址聚合)
        $est = @($all | Where-Object { $_.State -eq 'Established' })
        $byPid = $est | Group-Object OwningProcess | Sort-Object Count -Descending | Select-Object -First 10
        $conns = @()
        foreach ($x in $byPid) {
            $pn = ''
            try {
                $pp = Get-Process -Id ([int]$x.Name) -ErrorAction SilentlyContinue
                if ($pp) { $pn = [string]$pp.ProcessName }
            } catch { }
            $remote = ''
            try { $remote = [string]($x.Group | Select-Object -First 1).RemoteAddress } catch { }
            $conns += [pscustomobject]@{
                Name = $pn; Pid = [int]$x.Name; Count = $x.Count; Remote = $remote
            }
        }
        $o.Connections = $conns
    } catch { }
    return $o
}

# ---------------- 网络深度 ----------------
function Get-DPNetDeep {
    $o = [ordered]@{ Adapters = @(); DnsServers = @(); Errors = 0 }
    try {
        $st = Get-NetAdapterStatistics -ErrorAction Stop
        $arr = @()
        foreach ($s in $st) {
            $err = 0
            try { $err = [int]$s.ReceivedPacketErrors + [int]$s.OutboundPacketErrors } catch { $err = 0 }
            $arr += [pscustomobject]@{
                Name = [string]$s.Name
                RecvMB = [math]::Round(([double]$s.ReceivedBytes) / 1MB, 1)
                SendMB = [math]::Round(([double]$s.SentBytes) / 1MB, 1)
                Errors = $err
            }
            $o.Errors += $err
        }
        $o.Adapters = $arr
    } catch { }
    try {
        $dns = Get-DnsClientServerAddress -ErrorAction SilentlyContinue | Where-Object { $_.ServerAddresses }
        $arr = @()
        foreach ($d in $dns) {
            $arr += [pscustomobject]@{
                If = [string]$d.InterfaceAlias
                Servers = (@($d.ServerAddresses) -join ', ')
            }
        }
        $o.DnsServers = $arr
    } catch { }
    return $o
}

# ---------------- 系统深度(慢项, 缓存 30 秒) ----------------
function Get-DPSystemDeep {
    $now = Get-Date
    if ($script:DPSlowData -and (($now - $script:DPLastSlow).TotalSeconds -lt 30)) {
        return $script:DPSlowData
    }
    $o = [ordered]@{}

    # 计划任务: Get-ScheduledTask 很慢(2-4s)。只在缓存为空时收集一次,
    # 且不在首轮采集时做, 免得首屏卡死。
    if ($null -eq $script:DPTaskCache) {
        $script:DPTaskCache = $null
        $o.Tasks = $null
    } elseif ($script:DPTaskCache -is [hashtable]) {
        $o.Tasks = $script:DPTaskCache['Data']
    } else {
        $o.Tasks = $script:DPTaskCache.Data
    }

    # 页文件
    try {
        $pf = Get-CimInstance Win32_PageFileUsage -ErrorAction SilentlyContinue
        $arr = @()
        foreach ($p in $pf) {
            $alloc = 0; $cur = 0; $peak = 0
            try { $alloc = [int]$p.AllocatedBaseSize } catch { }
            try { $cur = [int]$p.CurrentUsage } catch { }
            try { $peak = [int]$p.PeakUsage } catch { }
            $arr += [pscustomobject]@{ Name = [string]$p.Name; AllocMB = $alloc; UsedMB = $cur; PeakMB = $peak }
        }
        $o.PageFiles = $arr
    } catch { $o.PageFiles = @() }

    # 会话
    try {
        $q = quser 2>$null
        $arr = @()
        if ($q) {
            foreach ($l in ($q | Select-Object -Skip 1)) {
                $t = ($l -replace '\s+', ' ').Trim()
                if ($t) { $arr += $t }
            }
        }
        $o.Sessions = $arr
    } catch { $o.Sessions = @() }

    # 补丁: 同样交给后台, 这里只读缓存
    if ($script:DPUpdateCache) {
        $o.Updates = @($script:DPUpdateCache.Data)
    } else {
        $o.Updates = @()
    }

    # 驱动(慢, 复用额外采集器已拿到的清单)
    try {
        if ($script:DSXDrivers -and @($script:DSXDrivers).Count -gt 0) {
            $bad = @($script:DSXDrivers | Where-Object { $_.Start -eq 'Auto' -and $_.State -ne 'Running' })
            $o.DriversStopped = @($bad | Select-Object -First 10 | ForEach-Object { [pscustomobject]@{ Name = [string]$_.Name; State = [string]$_.State } })
        } else {
            $o.DriversStopped = @()
        }
    } catch { $o.DriversStopped = @() }

    # 环境变量数量
    try {
        $envCount = 0
        try { $envCount += @([Environment]::GetEnvironmentVariables('Machine').Keys).Count } catch { }
        try { $envCount += @([Environment]::GetEnvironmentVariables('User').Keys).Count } catch { }
        $o.EnvVars = $envCount
    } catch { $o.EnvVars = 0 }

    # 句柄总数 / GDI 句柄
    try {
        $gdi = 0
        $h = Get-Process -ErrorAction SilentlyContinue | Measure-Object -Property HandleCount -Sum
        if ($h) { $gdi = [int64]$h.Sum }
        $o.TotalHandles = $gdi
    } catch { $o.TotalHandles = 0 }

    $script:DPSlowData = $o
    $script:DPLastSlow = $now
    return $o
}

# ---------------- 后台预热: 慢项(不阻塞首屏) ----------------
function Start-DPBackgroundWarmup {
    if ($script:DPBgStarted) { return }
    $script:DPBgStarted = $true

    $rs = [runspacefactory]::CreateRunspace()
    $rs.ApartmentState = 'MTA'
    $rs.ThreadOptions = 'ReuseThread'
    $rs.Open()

    $ps = [powershell]::Create()
    $ps.Runspace = $rs
    [void]$ps.AddScript({
        $out = @{}
        try {
            $tasks = Get-ScheduledTask -ErrorAction SilentlyContinue
            $out.Tasks = @{
                Total = @($tasks).Count
                Running = @($tasks | Where-Object { $_.State -eq 'Running' }).Count
                Ready = @($tasks | Where-Object { $_.State -eq 'Ready' }).Count
                Disabled = @($tasks | Where-Object { $_.State -eq 'Disabled' }).Count
            }
        } catch { $out.Tasks = $null }
        try {
            $up = @()
            foreach ($h in (Get-HotFix -ErrorAction SilentlyContinue | Sort-Object InstalledOn -Descending | Select-Object -First 6)) {
                $up += @{ Id = [string]$h.HotFixID; Date = '' }
            }
            $out.Updates = $up
        } catch { $out.Updates = @() }
        return $out
    })
    $handle = $ps.BeginInvoke()

    $script:DPBgJob = [pscustomobject]@{
        PS = $ps; Handle = $handle; Runspace = $rs; Done = $false; Result = $null
    }
}

function Receive-DPBackgroundWarmup {
    if (-not $script:DPBgJob -or $script:DPBgJob.Done) { return }
    $j = $script:DPBgJob
    if (-not $j.Handle.IsCompleted) { return }
    try {
        $res = $j.PS.EndInvoke($j.Handle)
        $data = $null
        if ($res -and $res.Count -gt 0) { $data = $res[0] }
        if ($data) {
            if ($data.ContainsKey('Tasks') -and $data.Tasks) {
                $script:DPTaskCache = [pscustomobject]@{ Stamp = Get-Date; Data = $data.Tasks }
            }
            if ($data.ContainsKey('Updates') -and $data.Updates) {
                $arr = @()
                foreach ($u in $data.Updates) {
                    $arr += [pscustomobject]@{ Id = [string]$u.Id; Date = '' }
                }
                $script:DPUpdateCache = [pscustomobject]@{ Stamp = Get-Date; Data = $arr }
            }
        }
    } catch { }
    try { $j.PS.Dispose() } catch { }
    try { $j.Runspace.Dispose() } catch { }
    $j.Done = $true
}

# ---------------- 综合: 获取深度快照 ----------------
function Get-DPDeepSnapshot {
    Receive-DPBackgroundWarmup
    $now = Get-Date
    $o = [ordered]@{}
    $script:DPCycle = [int]$script:DPCycle + 1

    # 首轮: 只采最便宜的几项, 让首屏秒开
    $firstRound = ($script:DPCycle -le 1) -and (-not $script:DPMid)

    # 每轮都采(便宜: 都在 1 秒内)
    $o.memDeep = Get-DPMemoryDeep
    $o.kernelObj = Get-DPKernelObjects

    # CPU 深度: 950ms, 放中频
    if (-not $firstRound) { $o.cpuDeep = Get-DPCpuDeep }
    else { $o.cpuDeep = $null }

    # TCP: 1.2 秒, 放中频
    $mid = ($script:DPCycle % 2 -eq 1) -or (-not $script:DPMid)
    if ($mid -and -not $firstRound) {
        $o.tcpState = Get-DPTcpState
        $script:DPTcpCache = $o.tcpState
    } elseif ($script:DPTcpCache) {
        $o.tcpState = $script:DPTcpCache
    } else {
        $o.tcpState = $null
    }

    # 磁盘/IO/句柄/线程/网卡: 都不算贵, 但首轮跳过
    if ($mid -and -not $firstRound) {
        $script:DPMid = [pscustomobject]@{
            DiskDeep = Get-DPDiskDeep
            ProcIO = Get-DPProcessIO
            HandleLeak = Get-DPHandleLeak
            ThreadStats = Get-DPThreadStats
            NetDeep = Get-DPNetDeep
        }
    }
    if ($script:DPMid) {
        $m = $script:DPMid
        $o.diskDeep = $m.DiskDeep
        $o.procIO = @($m.ProcIO)
        $o.handleLeak = $m.HandleLeak
        $o.threadStats = $m.ThreadStats
        $o.netDeep = $m.NetDeep
    } else {
        $o.diskDeep = $null
        $o.procIO = @()
        $o.handleLeak = $null
        $o.threadStats = $null
        $o.netDeep = $null
    }

    # 每 30 秒(本来就是缓存, 很便宜)
    $sysDeep = Get-DPSystemDeep
    foreach ($k in $sysDeep.Keys) { $o[$k] = $sysDeep[$k] }

    return $o
}
