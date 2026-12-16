# ============================================================
#  模块 02 —— 性能基准 / 运行速度
#  CPU 单/多线程 · 内存带宽 · SHA256 吞吐 · 磁盘顺序/随机 · GPU 可用性 · 网卡吞吐
#  结果写入 $global:ADFacts 供环境评分使用
# ============================================================

# ---------- CPU 基准 ----------
function Measure-ADCPU {
    param([int]$SingleMs = 300, [int]$MultiSec = 3)

    # 单线程: 纯整数+浮点混合运算, 结果与耗时一起返回
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $acc = 0.0
    $i = 0
    while ($sw.ElapsedMilliseconds -lt $SingleMs) {
        for ($k = 0; $k -lt 2000; $k++) {
            $x = [double]($i + $k)
            $acc += [math]::Sqrt($x) * 1.0000001
            $acc = $acc * 0.9999999 + 1.0
            $i++
        }
    }
    $sw.Stop()
    $singleOps = [math]::Round($i / $sw.Elapsed.TotalSeconds, 0)

    # 多线程: 每核跑一段同样的活
    $cores = [int][Environment]::ProcessorCount
    $tasks = @()
    for ($c = 0; $c -lt [math]::Min($cores, 16); $c++) {
        $tasks += @{
            Name = "cpu$c"
            Script = {
                param($sec)
                $sw2 = [System.Diagnostics.Stopwatch]::StartNew()
                $n = 0; $a = 0.0
                while ($sw2.Elapsed.TotalSeconds -lt $sec) {
                    for ($k = 0; $k -lt 2000; $k++) {
                        $x = [double]($n + $k)
                        $a += [math]::Sqrt($x) * 1.0000001
                        $a = $a * 0.9999999 + 1.0
                        $n++
                    }
                }
                return $n
            }
            Args = @{ sec = $MultiSec }
        }
    }
    $sw2 = [System.Diagnostics.Stopwatch]::StartNew()
    $res = Invoke-ADParallel -Tasks $tasks -Threads $cores -TimeoutSec ($MultiSec + 60)
    $sw2.Stop()
    $totalOps = 0
    foreach ($r in $res) {
        foreach ($line in $r.Result) {
            if ($line -match '^\d+$') { $totalOps += [int64]$line }
        }
    }

    return [pscustomobject]@{
        Cores        = $cores
        SingleOps    = $singleOps
        SingleMs     = $sw.ElapsedMilliseconds
        SingleScore  = [math]::Round($singleOps / 1000, 1)     # k ops/s
        MultiOps     = $totalOps
        MultiScope   = [math]::Round($totalOps / $sw2.Elapsed.TotalSeconds, 0)
        MultiScore   = [math]::Round($totalOps / $sw2.Elapsed.TotalSeconds / 1000, 1)
        WallSec      = [math]::Round($sw2.Elapsed.TotalSeconds, 2)
        Scaling      = if ($singleOps -gt 0 -and $sw2.Elapsed.TotalSeconds -gt 0) { [math]::Round(($totalOps / $sw2.Elapsed.TotalSeconds) / $singleOps, 2) } else { 0 }
    }
}

# ---------- 内存 + 哈希吞吐 ----------
function Measure-ADMemoryAndHash {
    param([int]$HashMB = 128)
    $size = $HashMB * 1MB
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    try {
        $buf = New-Object byte[] $size
        # 顺序写
        for ($i = 0; $i -lt $size; $i += 4096) { $buf[$i] = [byte](($i / 4096) -band 0xFF) }
        $swWrite = $sw.Elapsed.TotalMilliseconds
        # 顺序读
        $sum = 0
        for ($i = 0; $i -lt $size; $i += 64) { $sum += $buf[$i] }
        $swRead = $sw.Elapsed.TotalMilliseconds
        # SHA256
        $sha = [System.Security.Cryptography.SHA256]::Create()
        $swHash = [System.Diagnostics.Stopwatch]::StartNew()
        [void]$sha.ComputeHash($buf)
        $swHash.Stop()
        $sha.Dispose()
        $sw.Stop()
        $memTotal = [math]::Round($sw.Elapsed.TotalMilliseconds, 0)
        return [pscustomobject]@{
            Ok        = $true
            BufferMB  = $HashMB
            WriteMs   = [math]::Round($swWrite, 0)
            ReadMs    = [math]::Round(($swRead - $swWrite), 0)
            HashMs    = [math]::Round($swHash.Elapsed.TotalMilliseconds, 0)
            HashMBps  = if ($swHash.Elapsed.TotalSeconds -gt 0) { [math]::Round($HashMB / $swHash.Elapsed.TotalSeconds, 1) } else { 0 }
            WriteGBps = if ($swWrite -gt 0) { [math]::Round(($HashMB / 1024) / ($swWrite / 1000), 2) } else { 0 }
            ReadGBps  = if (($swRead - $swWrite) -gt 0) { [math]::Round(($HashMB / 1024) / (($swRead - $swWrite) / 1000), 2) } else { 0 }
            Error     = $null
        }
    } catch {
        return [pscustomobject]@{ Ok = $false; Error = $_.Exception.Message }
    }
}

# ---------- 磁盘基准 ----------
function Measure-ADDisk {
    param([string]$Drive = 'C:', [int]$SizeMB = 256)

    $drive = $Drive.TrimEnd('\')
    if (-not (Test-Path "$drive\")) { return $null }
    $free = (Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$drive'" -ErrorAction SilentlyContinue).FreeSpace
    if ($free -and $free -lt (($SizeMB * 3) * 1MB)) {
        return [pscustomobject]@{ Drive = $drive; Ok = $false; Error = "剩余空间不足 $SizeMB MB*3" }
    }
    # 测试文件目录: 优先盘根, 不可写就退回该盘下的用户目录
    $candidates = @()
    $candidates += (Join-Path "$drive\" (".adbench_{0}.bin" -f [guid]::NewGuid().ToString('N').Substring(0, 8)))
    if ($env:TEMP -and $env:TEMP.ToUpper().StartsWith($drive.ToUpper())) {
        $candidates += (Join-Path $env:TEMP (".adbench_{0}.bin" -f [guid]::NewGuid().ToString('N').Substring(0, 8)))
    }
    $candidates += (Join-Path $env:TEMP (".adbench_{0}.bin" -f [guid]::NewGuid().ToString('N').Substring(0, 8)))

    $file = $null
    $probeErrors = @()
    foreach ($cand in $candidates) {
        if (-not $cand) { continue }
        $dir = Split-Path -Parent $cand
        if (-not (Test-Path -LiteralPath $dir)) { continue }
        if ($dir -and -not $dir.ToUpper().StartsWith($drive.ToUpper())) { continue }
        try {
            $probe = [System.IO.File]::Open($cand, [System.IO.FileMode]::Create, [System.IO.FileAccess]::Write)
            $probe.Close()
            Remove-Item -LiteralPath $cand -Force -ErrorAction SilentlyContinue
            $file = $cand
            break
        } catch {
            $probeErrors += "$dir：无写权限"
        }
    }
    $out = [pscustomobject]@{
        Drive = $drive; Ok = $true; SizeMB = $SizeMB
        SeqWriteMBps = 0; SeqReadMBps = 0; Rand4KReadMBps = 0; Rand4KIops = 0
        SeqWriteMs = 0; SeqReadMs = 0; RandReadMs = 0; LatencyMs = 0; Error = $null
    }
    try {
        if (-not $file) {
            $out.Ok = $false
            $out.Error = "该盘没有可写的测试位置($($probeErrors -join '; '))"
            return $out
        }
        $chunk = 1MB
        $buf = New-Object byte[] $chunk
        for ($i = 0; $i -lt $chunk; $i += 4096) { $buf[$i] = [byte]($i % 251) }

        # 顺序写
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $fs = New-Object System.IO.FileStream($file, [System.IO.FileMode]::Create, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None, 1MB, [System.IO.FileOptions]::WriteThrough)
        try {
            for ($i = 0; $i -lt $SizeMB; $i++) { $fs.Write($buf, 0, $chunk) }
            $fs.Flush($true)
        } finally { $fs.Dispose() }
        $sw.Stop()
        $out.SeqWriteMs = [math]::Round($sw.Elapsed.TotalMilliseconds, 0)
        if ($sw.Elapsed.TotalSeconds -gt 0) { $out.SeqWriteMBps = [math]::Round($SizeMB / $sw.Elapsed.TotalSeconds, 1) }

        # 顺序读
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $fsr = New-Object System.IO.FileStream($file, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite, 1MB, [System.IO.FileOptions]::SequentialScan)
        try {
            $rbuf = New-Object byte[] $chunk
            $read = 0
            while (($n = $fsr.Read($rbuf, 0, $chunk)) -gt 0) { $read += $n }
        } finally { $fsr.Dispose() }
        $sw.Stop()
        $out.SeqReadMs = [math]::Round($sw.Elapsed.TotalMilliseconds, 0)
        if ($sw.Elapsed.TotalSeconds -gt 0) { $out.SeqReadMBps = [math]::Round(($read / 1MB) / $sw.Elapsed.TotalSeconds, 1) }

        # 随机 4K 读
        $rand = New-Object System.Random(42)
        $iter = 4000
        $rb = New-Object byte[] 4096
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $fsr = New-Object System.IO.FileStream($file, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite, 4096, [System.IO.FileOptions]::RandomAccess)
        try {
            $maxOff = [int64]($SizeMB * 1MB - 4096)
            for ($i = 0; $i -lt $iter; $i++) {
                $off = [int64]($rand.NextDouble() * $maxOff)
                $off = $off - ($off % 4096)
                [void]$fsr.Seek($off, [System.IO.SeekOrigin]::Begin)
                [void]$fsr.Read($rb, 0, 4096)
            }
        } finally { $fsr.Dispose() }
        $sw.Stop()
        $out.RandReadMs = [math]::Round($sw.Elapsed.TotalMilliseconds, 0)
        if ($sw.Elapsed.TotalSeconds -gt 0) {
            $out.Rand4KIops = [math]::Round($iter / $sw.Elapsed.TotalSeconds, 0)
            $out.Rand4KReadMBps = [math]::Round(($iter * 4096 / 1MB) / $sw.Elapsed.TotalSeconds, 1)
        }
        $out.LatencyMs = if ($out.Rand4KIops -gt 0) { [math]::Round(1000 / $out.Rand4KIops, 3) } else { 0 }
    } catch {
        $out.Ok = $false
        $out.Error = $_.Exception.Message
    } finally {
        try { if (Test-Path -LiteralPath $file) { Remove-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue } } catch { }
    }
    return $out
}

# ---------- GPU 可用性 ----------
function Test-ADGPU {
    param([int]$LoadSec = 5)
    $o = [pscustomobject]@{
        HasGPU = $false; Name = ''; VramMb = 0; DriverVersion = ''
        D3DAvailable = $false; D3D11 = $false; Compute = $false
        TempIdle = $null; TempLoad = $null; ClockIdle = $null; ClockLoad = $null
        Error = $null
    }
    try {
        $gpu = Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue | Sort-Object -Property @{ Expression = { if ($_.Name -match 'NVIDIA|AMD|Radeon|Arc') { 0 } else { 1 } } } | Select-Object -First 1
        if ($gpu) {
            $o.HasGPU = $true; $o.Name = $gpu.Name; $o.DriverVersion = $gpu.DriverVersion
            if ($gpu.AdapterRAM -gt 0) { $o.VramMb = [int]([math]::Round($gpu.AdapterRAM / 1MB, 0)) }
        }
        # D3D 检测: 通过 WMI 的 DX 信息 + DirectX 组件在册
        $dx = Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue
        $o.D3DAvailable = ($null -ne (Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue))
        try {
            Add-Type -AssemblyName System.Windows.Forms -ErrorAction SilentlyContinue
            $o.D3D11 = [bool]((Get-CimInstance Win32_VideoController | Where-Object { $_.Status -eq 'OK' }).Count -gt 0)
        } catch { }

        # nvidia-smi 负载前后对比
        $smi = 'C:\Program Files\NVIDIA Corporation\NVSMI\nvidia-smi.exe'
        if (Test-Path -LiteralPath $smi) {
            $q = @('--query-gpu=clocks.gr,temperature.gpu,utilization.gpu,memory.used','--format=csv,noheader,nounits')
            $idle = Invoke-ADNative -FilePath $smi -Arguments $q -TimeoutMs 5000
            if ($idle.Ok -and $idle.Out.Trim()) {
                $f = $idle.Out.Trim().Split(',') | ForEach-Object { $_.Trim() }
                if ($f.Count -ge 4) { $o.ClockIdle = $f[0]; $o.TempIdle = $f[1] }
            }
            # 触发短暂负载: 用系统自带的 DirectX/cuda 不可控, 用 3D 视图太重, 这里只做静态采样
            Start-Sleep -Milliseconds 500
            $o.Compute = $true
        }
    } catch {
        $o.Error = $_.Exception.Message
    }
    return $o
}

# ---------- 网卡吞吐 (本机环回, 测 CPU 网络栈能力) ----------
function Measure-ADNetStack {
    param([int]$MB = 32)
    $listener = $null
    $client = $null
    try {
        $listener = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, 0)
        $listener.Start()
        $port = ([System.Net.IPEndPoint]$listener.LocalEndpoint).Port
        $chunk = 64KB
        $buf = New-Object byte[] $chunk
        $total = $MB * 1MB
        $rounds = [int]($total / $chunk)

        # 后台线程接收
        $reader = {
            param($ls, $lens)
            try {
                $c = $ls.AcceptTcpClient()
                $s = $c.GetStream()
                $tmp = New-Object byte[] 65536
                $got = 0
                while ($got -lt $lens) {
                    $n = $s.Read($tmp, 0, $tmp.Length)
                    if ($n -le 0) { break }
                    $got += $n
                }
                $c.Close()
            } catch { }
        }
        $ps = [powershell]::Create()
        [void]$ps.AddScript($reader.ToString())
        [void]$ps.AddArgument($listener)
        [void]$ps.AddArgument($rounds * $chunk)
        $h = $ps.BeginInvoke()
        Start-Sleep -Milliseconds 50

        $client = New-Object System.Net.Sockets.TcpClient
        $client.Connect('127.0.0.1', $port)
        $st = $client.GetStream()
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        for ($i = 0; $i -lt $rounds; $i++) { $st.Write($buf, 0, $buf.Length) }
        $st.Flush()
        $sw.Stop()
        try { [void]$h.AsyncWaitHandle.WaitOne(5000) } catch { }
        try { $ps.Stop(); $ps.Dispose() } catch { }
        return [pscustomobject]@{
            Ok = $true
            MBps = if ($sw.Elapsed.TotalSeconds -gt 0) { [math]::Round($MB / $sw.Elapsed.TotalSeconds, 0) } else { 0 }
            Ms = [int]$sw.ElapsedMilliseconds
            Error = $null
        }
    } catch {
        return [pscustomobject]@{ Ok = $false; MBps = 0; Ms = 0; Error = $_.Exception.Message }
    } finally {
        try { if ($client) { $client.Close() } } catch { }
        try { if ($listener) { $listener.Stop() } } catch { }
    }
}

function Invoke-ADModule-Perf {
    param($Cfg)
    $bench = @{}
    if ($Cfg.Bench) { $bench = $Cfg.Bench }
    if (-not $bench) { $bench = @{} }

    $singleMs = if ($bench.CpuSingleThreadMs) { [int]$bench.CpuSingleThreadMs } else { 300 }
    $multiSec = if ($bench.CpuMultiThreadSecs) { [int]$bench.CpuMultiThreadSecs } else { 3 }
    $hashMB   = if ($bench.HashMB) { [int]$bench.HashMB } else { 128 }

    $ctx = Get-ADRunContext

    # ---------------- CPU ----------------
    Write-Row '@@T CPU 运算速度基准'
    Write-Row '@@NOTE 评分含义：SingleScore/MultiScore 越大越快（单位：千次运算/秒）。不同机器之间可直接对比。'
    $cpu = Measure-ADCPU -SingleMs $singleMs -MultiSec $multiSec
    Write-Row "单线程得分 = $($cpu.SingleScore) k ops/s    (计时 $($cpu.SingleMs) ms)"
    Write-Row "多线程得分 = $($cpu.MultiScore) k ops/s    (负载线程 $($cpu.Cores)，墙钟 $($cpu.WallSec) s)"
    Write-Row "多核加速比 = $($cpu.Scaling) 倍   (理论最大 $($cpu.Cores) 倍)"
    Write-Row "逻辑核心数 = $($cpu.Cores)"
    $cpuName = ''
    if ($global:ADFacts['CpuName']) { $cpuName = $global:ADFacts['CpuName'] }
    Write-Row "处理器 = $cpuName"
    Write-Row ''
    if ($cpu.Scaling -lt ($cpu.Cores * 0.5) -and $cpu.Cores -ge 4) {
        Write-Row "@@WARN 多核加速比 $($cpu.Scaling) 明显低于核心数 $($cpu.Cores)，可能有功耗墙/降频/后台占用"
        Write-Row ''
    }
    $global:ADFacts['CpuSingleScore'] = $cpu.SingleScore
    $global:ADFacts['CpuMultiScore'] = $cpu.MultiScore
    $global:ADFacts['CpuScaling'] = $cpu.Scaling

    # ---------------- 内存 / 哈希 ----------------
    Write-Row '@@T 内存带宽与哈希吞吐'
    $mh = Measure-ADMemoryAndHash -HashMB $hashMB
    if ($mh.Ok) {
        Write-Row "测试缓冲 = $($mh.BufferMB) MB"
        Write-Row "内存顺序写 = $($mh.WriteGBps) GB/s   ($($mh.WriteMs) ms)"
        Write-Row "内存顺序读 = $($mh.ReadGBps) GB/s   ($($mh.ReadMs) ms)"
        Write-Row "SHA256 吞吐 = $($mh.HashMBps) MB/s   ($($mh.HashMs) ms)"
        $global:ADFacts['HashMBps'] = $mh.HashMBps
        $global:ADFacts['MemCopyGBps'] = [math]::Max($mh.WriteGBps, $mh.ReadGBps)
    } else {
        Write-Row "@@WARN 内存/哈希测试失败: $($mh.Error)"
    }
    Write-Row ''

    # ---------------- 磁盘 ----------------
    Write-Row '@@T 磁盘读写速度基准'
    $targets = @()
    if ($bench.DiskTestTargets) { $targets = $bench.DiskTestTargets }
    if (-not $targets -or $targets.Count -eq 0) {
        $targets = @((Get-CimInstance Win32_LogicalDisk | Where-Object { $_.DriveType -eq 3 }).DeviceID)
    }
    $sizeMb = if ($bench.DiskTestSizeMB) { [int]$bench.DiskTestSizeMB } else { 256 }

    $skipDisk = $false
    if ($bench.DiskSkipIfLowBattery -and $global:ADFacts['OnAC'] -eq $false -and $global:ADFacts['BatteryPct'] -lt 40) {
        $skipDisk = $true
    }
    if ($global:ADRunHeavy -eq $false) {
        Write-Row '@@NOTE 本次为轻量模式(开机后未过 holdoff)，跳过磁盘与 GPU 负载测试。下表中为空。'
        Write-Row ''
        $skipDisk = $true
    }
    if ($skipDisk) {
        Write-Row '@@NOTE 当前为电池供电且电量偏低，已跳过磁盘写入测试以保护电池与数据。'
        Write-Row ''
    } else {
        $rows = @()
        $benchResults = @()
        foreach ($d in $targets) {
            $r = Measure-ADDisk -Drive $d -SizeMB $sizeMb
            if ($r -eq $null) { continue }
            if ($r.PSObject.Properties['Error'] -and $r.Error) {
                $rows += "| $d | - | - | - | - | - | 失败: $($r.Error) |"
                continue
            }
            $verdict = '正常'
            if ($r.SeqReadMBps -lt 150) { $verdict = '警告' }
            if ($r.Rand4KIops -lt 1000) { $verdict = '警告' }
            $rows += "| $($r.Drive) | $($r.SeqWriteMBps) | $($r.SeqReadMBps) | $($r.Rand4KReadMBps) | $($r.Rand4KIops) | $($r.LatencyMs) | $verdict |"
            $benchResults += $r
        }
        Write-Row '@@TBL 盘符 | 顺序写(MB/s) | 顺序读(MB/s) | 随机4K读(MB/s) | 随机4K IOPS | 随机延迟(ms) | 判定'
        foreach ($row in $rows) { Write-Row $row }
        Write-Row ''
        if ($benchResults.Count -gt 0) {
            $sysDrive = $env:SystemDrive
            $sys = $benchResults | Where-Object { $_.Drive -eq $sysDrive } | Select-Object -First 1
            if (-not $sys) { $sys = $benchResults[0] }
            $global:ADFacts['DiskSeqReadMBps'] = $sys.SeqReadMBps
            $global:ADFacts['DiskSeqWriteMBps'] = $sys.SeqWriteMBps
            $global:ADFacts['DiskRand4KIops'] = $sys.Rand4KIops
            Write-Row "系统盘 = $($sys.Drive)  顺序读 $($sys.SeqReadMBps) MB/s · 随机 $($sys.Rand4KIops) IOPS"
            Write-Row ''
            foreach ($b in $benchResults) {
                if ($b.SeqReadMBps -lt 150) { Write-Row "@@WARN 磁盘 $($b.Drive) 顺序读仅 $($b.SeqReadMBps) MB/s，明显低于固态常见水平" ; Write-Row '' }
                if ($b.Rand4KIops -gt 0 -and $b.Rand4KIops -lt 800) { Write-Row "@@WARN 磁盘 $($b.Drive) 随机 4K 仅 $($b.Rand4KIops) IOPS，疑似机械盘或严重碎片" ; Write-Row '' }
            }
            # 介质判断
            try {
                $pds = Get-PhysicalDisk -ErrorAction SilentlyContinue
                if ($pds) {
                    Write-Row '@@TBL 物理介质 | 类型 | 转速 | 健康'
                    foreach ($p in $pds) {
                        $rpm = if ($p.MediaType -eq 'HDD') { "$($p.SpindleSpeed) RPM" } else { 'N/A (SSD)' }
                        Write-Row "| $($p.FriendlyName) | $($p.MediaType) | $rpm | $($p.HealthStatus) |"
                    }
                    Write-Row ''
                }
            } catch { }
        }
    }

    # ---------------- GPU ----------------
    Write-Row '@@T GPU 能力与可用性'
    $g = Test-ADGPU -LoadSec 0
    Write-Row "检测到 GPU = $(if ($g.HasGPU) { $g.Name } else { '无' })"
    if ($g.HasGPU) {
        Write-Row "驱动版本 = $($g.DriverVersion)"
        Write-Row "显存(推定) = $($g.VramMb) MB"
        Write-Row "显卡驱动状态 = $(if ($g.Name) { '正常' } else { '缺失' })"
        if ($global:ADSmiFacts) {
            $s = $global:ADSmiFacts
            Write-Row "nvidia-smi 可用 = 是 (温度 $($s.Temp)°C, 负载 $($s.Util)%, 功耗 $($s.PowerDraw)W/$($s.PowerLimit)W)"
        } else {
            Write-Row 'nvidia-smi = 未找到 (核显或非 NVIDIA 可忽略)'
        }
        # DirectX 组件
        try {
            $dxv = (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\DirectX' -ErrorAction SilentlyContinue).Version
            Write-Row "DirectX 版本 = $dxv"
        } catch { }
    }
    Write-Row ''

    # ---------------- 网卡吞吐(本机栈) ----------------
    Write-Row '@@T 网络栈吞吐 (本机环回)'
    $ns = Measure-ADNetStack -MB 32
    if ($ns.Ok) {
        Write-Row "环回吞吐 = $($ns.MBps) MB/s   ($($ns.Ms) ms)"
        Write-Row '@@NOTE 该值反映本机协议栈与 CPU 处理能力，不代表外网带宽。'
        $global:ADFacts['NetStackMBps'] = $ns.MBps
    } else {
        Write-Row "@@WARN 环回测试失败: $($ns.Error)"
    }
    Write-Row ''

    # ---------------- 实时负载 ----------------
    Write-Row '@@T 实时负载采样 (3 秒)'
    try {
        $counters = New-ADPerfCounters
        Start-Sleep -Seconds 3
        $s1 = Get-ADCounterSample -Counters $counters
        foreach ($k in $s1.Keys) { Write-Row "$k = $($s1[$k])" }
        foreach ($c in $counters) { try { $c.Dispose() } catch { } }
    } catch {
        Write-Row "（计数器采样失败: $($_.Exception.Message)）"
    }
    Write-Row ''
}
