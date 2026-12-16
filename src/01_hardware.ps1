# ============================================================
#  模块 01 —— 硬件状态
#  传感器(温度/风扇/电池)、基础指标(CPU/RAM/GPU/磁盘/网卡)、健康度
# ============================================================

function Get-ADTempSources {
    # 汇总所有能拿到的温度/风扇来源; 返回 { name, value, unit, source }
    $res = [System.Collections.Generic.List[object]]::new()

    # 1) WMI 热区 (多数主板/部分笔记本提供)
    try {
        $tz = Get-CimInstance -Namespace 'root/wmi' -ClassName 'MSAcpi_ThermalZoneTemperature' -ErrorAction Stop
        foreach ($z in $tz) {
            $v = [math]::Round(($z.CurrentTemperature / 10) - 273.15, 1)
            if ($v -gt -50 -and $v -lt 200) {
                $res.Add([pscustomobject]@{ Name = "热区($($z.InstanceName))"; Value = $v; Unit = '°C'; Source = 'MSAcpi_ThermalZone' })
            }
        }
    } catch { }

    # 2) 惠普/戴尔/联想等厂商 WMI 温度类
    $vendorClasses = @(
        @{ NS = 'root\wmi'; C = 'HPBIOS_ThermalZone'; P = 'Temp' },
        @{ NS = 'root\wmi'; C = 'DellBatteryTemperature'; P = 'Temp' },
        @{ NS = 'root\wmi'; C = 'Lenovo_ThermalZone'; P = 'Temperature' }
    )
    foreach ($vc in $vendorClasses) {
        try {
            $items = Get-CimInstance -Namespace $vc.NS -ClassName $vc.C -ErrorAction Stop
            foreach ($it in $items) {
                $val = $it.($vc.P)
                if ($null -ne $val) {
                    $res.Add([pscustomobject]@{ Name = ("$($vc.C)"); Value = $val; Unit = '°C'; Source = '厂商WMI' })
                }
            }
        } catch { }
    }

    # 3) LibreHardwareMonitor / OpenHardwareMonitor 的 WMI 命名空间
    foreach ($ns in 'root\LibreHardwareMonitor', 'root\OpenHardwareMonitor', 'root\HardwareMonitor') {
        try {
            $sensors = Get-CimInstance -Namespace $ns -ClassName Sensor -ErrorAction Stop
            foreach ($s in $sensors) {
                if ($s.SensorType -match 'Temperature|Fan|Voltage|Load') {
                    $unit = switch -Regex ($s.SensorType) {
                        'Temperature' { '°C' }
                        'Fan'         { 'RPM' }
                        'Voltage'     { 'V' }
                        'Load'        { '%' }
                        default       { '' }
                    }
                    $res.Add([pscustomobject]@{ Name = "$($s.Identifier)/$($s.Name)"; Value = $s.Value; Unit = $unit; Source = 'LHM/OHM' })
                }
            }
        } catch { }
    }

    # 4) nvidia-smi
    $smi = 'C:\Program Files\NVIDIA Corporation\NVSMI\nvidia-smi.exe'
    if (Test-Path -LiteralPath $smi) {
        $r = Invoke-ADNative -FilePath $smi -Arguments @('--query-gpu=name,temperature.gpu,fan.speed,utilization.gpu,memory.used,memory.total,clocks.gr,clocks.mem,power.draw,power.limit','--format=csv,noheader,nounits') -TimeoutMs 8000
        if ($r.Ok -and $r.Out) {
            foreach ($line in ($r.Out -split "`r?`n")) {
                if (-not $line.Trim()) { continue }
                $f = $line.Split(',') | ForEach-Object { $_.Trim() }
                if ($f.Count -ge 10) {
                    $res.Add([pscustomobject]@{ Name = "GPU $($f[0]) 温度"; Value = [double]$f[1]; Unit = '°C'; Source = 'nvidia-smi' })
                    if ($f[2] -ne '[N/A]') { $res.Add([pscustomobject]@{ Name = "GPU 风扇"; Value = [double]$f[2]; Unit = '%'; Source = 'nvidia-smi' }) }
                    $global:ADSmiFacts = [pscustomobject]@{
                        Name = $f[0]; Temp = $f[1]; Fan = $f[2]; Util = $f[3]
                        MemUsed = $f[4]; MemTotal = $f[5]; CoreClock = $f[6]; MemClock = $f[7]
                        PowerDraw = $f[8]; PowerLimit = $f[9]
                    }
                }
            }
        }
    }

    # 5) 电池温度(少数机型提供)
    try {
        $bat = Get-CimInstance -Namespace 'root/wmi' -ClassName 'BatteryStatus' -ErrorAction SilentlyContinue
        foreach ($b in $bat) {
            if ($null -ne $b.Temperature -and $b.Temperature -gt 0) {
                $res.Add([pscustomobject]@{ Name = '电池温度'; Value = [math]::Round($b.Temperature / 10, 1); Unit = '°C'; Source = 'BatteryStatus' })
            }
        }
    } catch { }

    return ,$res
}

function Invoke-ADModule-Hardware {
    param($Cfg)

    # ---------------- 整机概览 ----------------
    Write-Row '@@T 整机概览'
    $cs = @(Get-ADCim -Class Win32_ComputerSystem)
    $os = @(); try { foreach ($x in (Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop)) { $os += $x } } catch { }
    $bios = @(Get-ADCim -Class Win32_BIOS)
    $bb = @(Get-ADCim -Class Win32_BaseBoard)
    if ($cs.Count -gt 0) {
        Write-Row "厂商 = $(Get-ADProp $cs[0] 'Manufacturer')"
        Write-Row "型号 = $(Get-ADProp $cs[0] 'Model')"
        Write-Row "系统类型 = $(Get-ADProp $cs[0] 'SystemType')"
        $tpm = 0; try { if ($cs[0].TotalPhysicalMemory) { $tpm = $cs[0].TotalPhysicalMemory } } catch { }; Write-Row "物理内存 = $(Convert-ADToGb $tpm) GB"
    }
    if ($bios.Count -gt 0) {
        Write-Row "BIOS = $(Get-ADProp $bios[0] 'Manufacturer') $(Get-ADProp $bios[0] 'SMBIOSBIOSVersion') ($(Get-ADProp $bios[0] 'ReleaseDate'))"
    }
    if ($bb.Count -gt 0) {
        Write-Row "主板 = $(Get-ADProp $bb[0] 'Manufacturer') $(Get-ADProp $bb[0] 'Product')"
    }
    if ($os.Count -gt 0) {
        Write-Row "操作系统 = $(Get-ADProp $os[0] 'Caption') $(Get-ADProp $os[0] 'Version') build $(Get-ADProp $os[0] 'BuildNumber')"
    }
    Write-Row ''

    # ---------------- CPU ----------------
    Write-Row '@@T CPU'
    $cpu = @(Get-ADCim -Class Win32_Processor)
    $cpuName = 'unknown'
    if ($cpu.Count -gt 0) {
        $c = $cpu[0]
        $cpuName = Get-ADProp $c 'Name' 'unknown'
        Write-Row "型号 = $cpuName"
        Write-Row "物理核心 / 逻辑核心 = $(Get-ADProp $c 'NumberOfCores') / $(Get-ADProp $c 'NumberOfLogicalProcessors')"
        Write-Row "标称主频 = $(Get-ADProp $c 'MaxClockSpeed') MHz"
        Write-Row "L2/L3 缓存 = $(Convert-ADBytes (Get-ADProp $c 'L2CacheSize' 0)) / $(Convert-ADBytes (Get-ADProp $c 'L3CacheSize' 0))"
        Write-Row "虚拟化固件 = $(Get-ADProp $c 'VirtualizationFirmwareEnabled')   VMM 监控 = $(Get-ADProp $c 'VMMonitorModeExtensions')   SLAT = $(Get-ADProp $c 'SecondLevelAddressTranslationExtensions')"
        Write-Row "当前负载(总) = $(Get-ADProp $c 'LoadPercentage') %"
        Write-Row "处理器架构 = $(Get-ADProp $c 'AddressWidth') 位 / $(Get-ADProp $c 'DataWidth') 位"
        $global:ADFacts['CpuName'] = $cpuName
        $global:ADFacts['LogicalCores'] = [int](Get-ADProp $c 'NumberOfLogicalProcessors' 0)
        $global:ADFacts['PhysicalCores'] = [int](Get-ADProp $c 'NumberOfCores' 0)
        $global:ADFacts['CpuMaxClock'] = [int](Get-ADProp $c 'MaxClockSpeed' 0)
        $global:ADFacts['VirtEnabled'] = [bool](Get-ADProp $c 'VirtualizationFirmwareEnabled' $false)
        $load = Get-ADProp $c 'LoadPercentage' 0
        if ($load -gt 85) {
            Write-Row "@@WARN CPU 当前负载 $load%，明显偏高"
        }
    }

    # 当前频率(性能计数器)
    try {
        $pcf = New-Object System.Diagnostics.PerformanceCounter('Processor Information', '% of Maximum Frequency', '_Total', $true)
        [void]$pcf.NextValue()
        Start-Sleep -Milliseconds 350
        $freqPct = [math]::Round($pcf.NextValue(), 1)
        Write-Row "当前频率占标称比 = $freqPct %"
        $pcf.Dispose()
    } catch { }

    # C 状态/节能
    try {
        $pc = (Get-CimInstance Win32_PerfFormattedData_Counters_ProcessorInformation -ErrorAction SilentlyContinue | Where-Object { $_.Name -eq '_Total' })
        if ($pc) {
            Write-Row "处理器空闲时间 = $($pc.PercentIdleTime) %"
            Write-Row "中断时间 = $($pc.PercentInterruptTime) %"
            Write-Row "DPC 时间 = $($pc.PercentDPCTime) %"
        }
    } catch { }
    Write-Row ''

    # ---------------- 内存 ----------------
    Write-Row '@@T 内存'
    $mem = @()
    try {
        $memRaw = Get-CimInstance -ClassName Win32_PhysicalMemory -ErrorAction Stop
        foreach ($x in $memRaw) { $mem += $x }
    } catch { }
    $memTotalBytes = [double]0
    Write-Row "@@NOTE 检测到 $($mem.Count) 条内存"
    if ($mem.Count -gt 0) {
        Write-Row '@@TBL 插槽 | 容量(GB) | 频率(MHz) | 厂商 | 类型 | 序列号'
        foreach ($mm in $mem) {
            $capBytes = [double]0
            try { if ($mm.Capacity) { $capBytes = [double]$mm.Capacity } } catch { }
            $memTotalBytes = [double]$memTotalBytes + $capBytes
            $mtv = 0
            try { if ($null -ne $mm.SMBIOSMemoryType) { $mtv = [int]$mm.SMBIOSMemoryType } } catch { }
            $typeName = '未知'
            if ($mtv -eq 26) { $typeName = 'DDR4' }
            elseif ($mtv -eq 34) { $typeName = 'DDR5' }
            elseif ($mtv -eq 24) { $typeName = 'DDR3' }
            elseif ($mtv -eq 20) { $typeName = 'DDR' }
            elseif ($mtv -eq 21) { $typeName = 'DDR2' }
            $bl = '-'; try { if ($mm.BankLabel) { $bl = $mm.BankLabel } } catch { }
            $sp = '-'; try { if ($mm.Speed) { $sp = $mm.Speed } } catch { }
            $mf = '-'; try { if ($mm.Manufacturer) { $mf = $mm.Manufacturer } } catch { }
            $sn = '-'; try { if ($mm.SerialNumber) { $sn = $mm.SerialNumber.Trim() } } catch { }
            Write-Row "| $bl | $(Convert-ADToGb $capBytes) | $sp | $mf | $typeName | $sn |"
        }
        Write-Row ''
    }
    $totalBytes = $memTotalBytes
    $availBytes = $null
    if ($os.Count -gt 0) {
        $freeKb = 0; try { if ($os[0].FreePhysicalMemory) { $freeKb = [double]$os[0].FreePhysicalMemory } } catch { }
        $availBytes = [double]$freeKb * 1KB
        Write-Row "总物理内存 = $(Convert-ADToGb $totalBytes) GB"
        Write-Row "当前可用 = $(Convert-ADBytes $availBytes 1)"
        if ($totalBytes -gt 0) {
            $pct = [math]::Round(($totalBytes - $availBytes) / $totalBytes * 100, 1)
            Write-Row "已用占比 = $pct %"
            $global:ADFacts['MemTotalGb'] = Convert-ADToGb $totalBytes
            $global:ADFacts['MemUsedPct'] = $pct
            if ($pct -gt 90) { Write-Row "@@WARN 内存使用 ${pct}%，接近上限" }
        }
    }
    # 提交/页面文件
    try {
        $pf = Get-CIMInstance Win32_PageFileUsage -ErrorAction SilentlyContinue
        if ($pf) {
            Write-Row '@@TBL 页面文件 | 当前大小(MB) | 峰值(MB) | 位置'
            foreach ($p in $pf) { Write-Row "| $($p.Name) | $($p.CurrentUsage) | $($p.PeakUsage) | $($p.Name) |" }
            Write-Row ''
        }
        $memPerf = Get-CimInstance Win32_PerfFormattedData_PerfOS_Memory -ErrorAction SilentlyContinue
        if ($memPerf) {
            Write-Row "提交内存 = $(Convert-ADToGb ($memPerf.CommittedBytes)) GB / 上限 $(Convert-ADToGb ($memPerf.CommitLimit)) GB"
            Write-Row "缓存 = $(Convert-ADBytes $memPerf.CacheBytes 1)   非分页 = $(Convert-ADBytes $memPerf.PoolNonpagedBytes 1)   分页 = $(Convert-ADBytes $memPerf.PoolPagedBytes 1)"
            Write-Row "页面错误/秒 = $($memPerf.PagesPerSec)   硬错误/秒 = $($memPerf.PageFaultsPerSec)"
        }
    } catch { }
    Write-Row ''

    # ---------------- 显卡 ----------------
    Write-Row '@@T 显卡 / GPU'
    $gpus = Get-ADCim -Class Win32_VideoController
    if ($gpus.Count -gt 0) {
        Write-Row '@@TBL 名称 | 驱动版本 | 驱动日期 | 显存 | 状态 | 分辨率'
        foreach ($g in $gpus) {
            $hRes = Get-ADProp $g 'CurrentHorizontalResolution' $null
            $vRes = Get-ADProp $g 'CurrentVerticalResolution' $null
            $hz   = Get-ADProp $g 'CurrentRefreshRate' $null
            $res = if ($hRes -and $vRes) { if ($hz) { "$hRes x $vRes @ $hz Hz" } else { "$hRes x $vRes" } } else { '-' }
            $vram = Get-ADProp $g 'AdapterRAM' 0
            $vramText = if ([double]$vram -gt 0) { Convert-ADBytes $vram 0 } else { '共享/未知' }
            Write-Row "| $(Get-ADProp $g 'Name') | $(Get-ADProp $g 'DriverVersion') | $(Get-ADProp $g 'DriverDate') | $vramText | $(Get-ADProp $g 'Status') | $res |"
        }
        Write-Row ''
    }
    if ($global:ADSmiFacts) {
        $s = $global:ADSmiFacts
        Write-Row '@@T NVIDIA 实时状态 (nvidia-smi)'
        Write-Row "显卡 = $($s.Name)"
        Write-Row "温度 = $($s.Temp) °C   风扇 = $($s.Fan) %   负载 = $($s.Util) %"
        Write-Row "显存 = $($s.MemUsed) / $($s.MemTotal) MiB"
        Write-Row "核心频率 = $($s.CoreClock) MHz   显存频率 = $($s.MemClock) MHz"
        Write-Row "功耗 = $($s.PowerDraw) W / 上限 $($s.PowerLimit) W"
        $global:ADFacts['GpuName'] = $s.Name
        Write-Row ''
        # 显存总量：优先 nvidia-smi
        if ($s.MemTotal -match '^\d+$') { $global:ADFacts['GpuVramMb'] = [int]$s.MemTotal }
    } elseif ($gpus.Count -gt 0) {
        $vram = 0
        foreach ($g in $gpus) {
            $ar = [double](Get-ADProp $g 'AdapterRAM' 0)
            if ($ar -gt $vram) { $vram = $ar }
        }
        $global:ADFacts['GpuVramMb'] = [int]([math]::Round($vram / 1MB, 0))
        Write-Row "（未找到 nvidia-smi，显存取 WMI 值 $(Convert-ADBytes $vram 0)，可能不准）"
        Write-Row ''
    }

    # ---------------- 磁盘 ----------------
    Write-Row '@@T 磁盘与分区'
    $disks = Get-ADCim -Class Win32_DiskDrive
    if ($disks.Count -gt 0) {
        Write-Row '@@TBL 磁盘编号 | 型号 | 接口 | 容量 | 分区数 | 状态 | 序列号'
        foreach ($d in $disks) {
            Write-Row "| $((Get-ADProp $d 'Index')) | $((Get-ADProp $d 'Model')) | $((Get-ADProp $d 'InterfaceType')) | $(Convert-ADToGb (Get-ADProp $d 'Size' 0)) GB | $((Get-ADProp $d 'Partitions')) | $((Get-ADProp $d 'Status')) | $((Get-ADProp $d 'SerialNumber')) |"
        }
        Write-Row ''
    }

    # 每块盘的 SMART / 健康
    try {
        Write-Row '@@T 磁盘健康 (SMART / 预测故障)'
        $pd = Get-CimInstance -Namespace 'root\wmi' -ClassName 'MSStorageDriver_FailurePredictStatus' -ErrorAction SilentlyContinue
        if ($pd) {
            Write-Row '@@TBL 实例 | 预测故障 | 原因'
            foreach ($x in $pd) {
                $warn = if ($x.PredictFailure) { '异常' } else { '正常' }
                Write-Row "| $($x.InstanceName) | $warn | $($x.Reason) |"
            }
            Write-Row ''
        }
        # 通过 storage 模块读 SMART
        $sc = $null
        try { $sc = Import-Module Storage -PassThru -ErrorAction Stop } catch { }
        if (Get-Command Get-PhysicalDisk -ErrorAction SilentlyContinue) {
            $pds = Get-PhysicalDisk -ErrorAction SilentlyContinue
            if ($pds) {
                Write-Row '@@TBL 物理盘 | 介质 | 健康状态 | 运行状态 | 温度 | 已写入 | 已读取'
                foreach ($p in $pds) {
                    $tel = $null
                    try { $tel = $p | Get-StorageReliabilityCounter -ErrorAction SilentlyContinue } catch { }
                    $temp = if ($tel -and $tel.Temperature) { "$($tel.Temperature) °C" } else { '-' }
                    Write-Row "| $($p.FriendlyName) | $($p.MediaType) | $($p.HealthStatus) | $($p.OperationalStatus) | $temp | $(Convert-ADBytes $p.WriteBytes) | $(Convert-ADBytes $p.ReadBytes) |"
                }
                Write-Row ''
            }
        }
    } catch {
        Write-Row "（SMART 读取受限: $($_.Exception.Message)）"
        Write-Row ''
    }

    # 分区容量
    $vols = @()
    try { foreach ($x in (Get-CimInstance -ClassName Win32_LogicalDisk -ErrorAction Stop)) { $vols += $x } } catch { }
    if ($vols.Count -gt 0) {
        Write-Row '@@TBL 盘符 | 卷标 | 文件系统 | 总容量 | 可用 | 使用率'
        foreach ($v in $vols) {
            $dev = ''; $vol = ''; $fs = ''
            $size = [double]0; $freeBytes = [double]0
            try { $dev = [string]$v.DeviceID } catch { }
            try { $vol = [string]$v.VolumeName } catch { }
            try { $fs = [string]$v.FileSystem } catch { }
            try { if ($v.Size) { $size = [double]$v.Size } } catch { }
            try { if ($v.FreeSpace) { $freeBytes = [double]$v.FreeSpace } } catch { }
            $pct = if ($size -gt 0) { [math]::Round(($size - $freeBytes) / $size * 100, 1) } else { 0 }
            $verdict = if ($pct -ge 95) { '临界' } elseif ($pct -ge 85) { '警告' } else { '正常' }
            Write-Row "| $dev | $vol | $fs | $(Convert-ADToGb $size) GB | $(Convert-ADToGb $freeBytes) GB | $pct % $verdict |"
            if ($dev -and $dev.ToUpper() -eq $env:SystemDrive.ToUpper()) {
                $global:ADFacts['SysFreeGb'] = Convert-ADToGb $freeBytes
            }
            if ($pct -ge 90) { Write-Row "@@WARN 磁盘 $dev 使用率 ${pct}%，空间紧张" }
        }
        Write-Row ''
    }

    # ---------------- 网络适配器 ----------------
    Write-Row '@@T 网络适配器 (硬件层)'
    $nics = Get-CimInstance Win32_NetworkAdapter -ErrorAction SilentlyContinue
    $phy = $nics | Where-Object { $_.PhysicalAdapter -eq $true }
    if ($phy) {
        Write-Row '@@TBL 名称 | MAC | 速率(Mbps) | 状态 | 类型 | 厂商'
        foreach ($n in $phy) {
            Write-Row "| $($n.Name) | $($n.MACAddress) | $(if ($n.Speed -and $n.Speed -gt 0) { [math]::Round($n.Speed/1MB*8, 0) } else { '-' }) | $($n.NetConnectionStatus) | $($n.AdapterType) | $($n.Manufacturer) |"
        }
        Write-Row ''
    }
    Write-Row '@@TBL 适配器名称 | 说明 | IPv4 | IPv6 | 网关'
    $ips = Get-CimInstance Win32_NetworkAdapterConfiguration -ErrorAction SilentlyContinue | Where-Object { $_.IPEnabled }
    foreach ($ip in $ips) {
        $v4 = ($ip.IPAddress | Where-Object { $_ -notmatch ':' }) -join ', '
        $v6 = ($ip.IPAddress | Where-Object { $_ -match ':' }) -join ', '
        Write-Row "| $($ip.Description) | $($ip.Caption) | $v4 | $v6 | $(($ip.DefaultIPGateway) -join ', ') |"
    }
    Write-Row ''

    # ---------------- 传感器 ----------------
    Write-Row '@@T 传感器 (温度 / 风扇 / 电压)'
    $srcs = Get-ADTempSources
    if ($srcs -and $srcs.Count -gt 0) {
        Write-Row '@@TBL 传感器 | 数值 | 单位 | 来源'
        foreach ($s in $srcs) { Write-Row "| $($s.Name) | $($s.Value) | $($s.Unit) | $($s.Source) |" }
        Write-Row ''
        $maxTempStr = ''
        $hot = $srcs | Where-Object { $_.Unit -eq '°C' -and [double]$_.Value -gt 90 }
        if ($hot) {
            foreach ($h in $hot) { Write-Row "@@WARN $($h.Name) = $($h.Value)°C，温度偏高" }
            Write-Row ''
        }
        $fans = $srcs | Where-Object { $_.Unit -eq 'RPM' }
        $hotFans = $fans | Where-Object { [double]$_.Value -le 0 }
        if ($hotFans) { Write-Row "@@WARN 有风扇读数为 0，可能是停转或读不到" ; Write-Row '' }
        $global:ADFacts['TempSources'] = $srcs.Count
    } else {
        Write-Row '本机没有可读的传感器数据源。'
        Write-Row '@@NOTE 常见原因：1) 笔记本未提供 ACPI 热区；2) 未安装 LibreHardwareMonitor；3) 需要在管理员下读取。'
        Write-Row '      可放入 C:\systemtools_windows\AutoDiag\tools\LibreHardwareMonitor\ 并开启其 WMI 提供器，本脚本会自动识别。'
        Write-Row ''
    }

    # ---------------- 电池 ----------------
    Write-Row '@@T 电池 / 供电'
    try {
        $bat = Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue
        if ($bat) {
            foreach ($b in $bat) {
                $statusText = switch ($b.BatteryStatus) {
                    1 { '放电中' } 2 { '交流电供电' } 3 { '完全充电' } 4 { '低电量' }
                    5 { '临界' } 6 { '充电中' } 7 { '充电中(高)' } 8 { '充电中(低)' } 9 { '充电中(临界)' }
                    10 { '未定义' } 11 { '部分充电' } default { "$($b.BatteryStatus)" }
                }
                Write-Row "电池 = $($b.Name)"
                Write-Row "状态 = $statusText"
                Write-Row "剩余电量 = $($b.EstimatedChargeRemaining) %"
                Write-Row "预计可用 = $($b.EstimatedRunTime) 分钟"
                Write-Row "设计电压 = $($b.DesignVoltage) mV   当前电压 = $($b.Voltage) mV"
                $global:ADFacts['BatteryPct'] = [int]$b.EstimatedChargeRemaining
                $global:ADFacts['OnAC'] = ($b.BatteryStatus -in 2,6,7,8,9,3)
                if ($b.EstimatedChargeRemaining -lt 20 -and $b.BatteryStatus -eq 1) {
                    Write-Row "@@WARN 电量低 $($b.EstimatedChargeRemaining)%，且正在放电"
                }
            }
            # 电池健康
            $full = Get-CimInstance -Namespace 'root\wmi' -ClassName 'BatteryFullChargedCapacity' -ErrorAction SilentlyContinue
            $des = Get-CimInstance -Namespace 'root\wmi' -ClassName 'BatteryStaticData' -ErrorAction SilentlyContinue
            if ($full -and $des) {
                $f = $full[0].FullChargedCapacity
                $d = $des[0].DesignedCapacity
                if ($d -gt 0) {
                    $wear = [math]::Round((1 - ($f / $d)) * 100, 1)
                    Write-Row "设计容量 = $d mWh   满充容量 = $f mWh   损耗 = $wear %"
                    if ($wear -gt 25) { Write-Row "@@WARN 电池损耗 ${wear}%，容量衰减明显" }
                }
            }
        } else {
            Write-Row '（本机无电池或未检测到，台式机可忽略）'
        }
    } catch {
        Write-Row "（电池信息读取失败: $($_.Exception.Message)）"
    }
    Write-Row ''

    # ---------------- 设备异常 ----------------
    Write-Row '@@T 设备管理器异常项'
    try {
        $bad = Get-CimInstance Win32_PnPEntity -ErrorAction SilentlyContinue | Where-Object { $_.ConfigManagerErrorCode -ne 0 }
        if ($bad) {
            Write-Row '@@TBL 设备 | 错误码 | 说明'
            foreach ($b in $bad) {
                $desc = switch ($b.ConfigManagerErrorCode) {
                    1 { '设备未正确配置' } 3 { '驱动损坏或内存不足' } 10 { '设备无法启动' }
                    12 { '资源不足' } 18 { '需重新安装驱动' } 22 { '设备被禁用' } 28 { '驱动未安装' }
                    31 { '设备无法加载驱动' } 43 { '设备报告故障' } default { '错误码' }
                }
                Write-Row "| $($b.Name) | $($b.ConfigManagerErrorCode) | $desc |"
            }
            Write-Row ''
            Write-Row "@@WARN 有 $($bad.Count) 个设备处于异常状态"
            Write-Row ''
        } else {
            Write-Row '@@OK 设备管理器无异常项'
            Write-Row ''
        }
    } catch {
        Write-Row "（设备状态读取失败: $($_.Exception.Message)）"
        Write-Row ''
    }
}
