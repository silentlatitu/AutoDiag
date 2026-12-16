# ============================================================
#  模块 99 —— 汇总 / 评分 / 报告生成
# ============================================================

function Get-ADScores {
    param($Facts)
    $s = [ordered]@{}
    # CPU：以本机量级(i5-14450HX 单核约 4.5k / 多核约 35k ops/s)为 100 分基准
    $single = if ($Facts['CpuSingleScore']) { [double]$Facts['CpuSingleScore'] } else { 0 }
    $multi  = if ($Facts['CpuMultiScore'])  { [double]$Facts['CpuMultiScore'] }  else { 0 }
    if ($single -gt 0) { $s['CPU 单核'] = [math]::Min(100, [math]::Round($single / 4.5, 0)) }
    if ($multi -gt 0)  { $s['CPU 多核'] = [math]::Min(100, [math]::Round($multi / 35, 0)) }
    # 内存：16 GB 记 60 分，32 GB 满分
    $memT = if ($Facts['MemTotalGb']) { [double]$Facts['MemTotalGb'] } else { 0 }
    if ($memT -gt 0) { $s['内存容量'] = [math]::Min(100, [math]::Round($memT / 32 * 100, 0)) }
    # 磁盘：顺序读 500 MB/s = 60 分，3000 MB/s 满分
    $seq = if ($Facts['DiskSeqReadMBps']) { [double]$Facts['DiskSeqReadMBps'] } else { 0 }
    if ($seq -gt 0) { $s['磁盘速度'] = [math]::Min(100, [math]::Round($seq / 3000 * 100, 0)) }
    # 网络：丢包 0% = 满分，延迟越高扣越多；无丢包且低延迟才算好
    $loss = $Facts['NetLossPct']
    $lat  = $Facts['NetNodeLatency']
    if ($null -ne $loss) {
        $netScore = [double]100
        $netScore -= ([double]$loss * 8)
        if ($null -ne $lat -and [double]$lat -gt 0) {
            # 延迟 30ms 以内不扣，之后每 10ms 扣 3 分
            if ([double]$lat -gt 30) { $netScore -= (([double]$lat - 30) / 10 * 3) }
        }
        $s['网络质量'] = [math]::Max(0, [math]::Round($netScore, 0))
    }
    # 存储余量：100 GB 满分，10 GB 以下接近 0
    $free = if ($Facts['SysFreeGb']) { [double]$Facts['SysFreeGb'] } else { 0 }
    if ($free -gt 0) { $s['存储余量'] = [math]::Min(100, [math]::Round($free / 100 * 100, 0)) }
    # 温度：越低越好，75℃ 以上开始扣
    if ($Facts['MaxTempC'] -ne $null) {
        $t = [double]$Facts['MaxTempC']
        $s['散热状态'] = [math]::Max(0, [math]::Min(100, [math]::Round(120 - $t, 0)))
    }
    return $s
}

function Get-ADVerdict {
    param([double]$Score)
    if ($Score -ge 85) { return '优秀' }
    if ($Score -ge 70) { return '良好' }
    if ($Score -ge 55) { return '一般' }
    if ($Score -ge 40) { return '偏弱' }
    return '需关注'
}

function Invoke-ADModule-Summary {
    param($Cfg)
    $ctx = Get-ADRunContext
    $facts = $global:ADFacts

    # ---------------- 耗时 ----------------
    $ctx.Timer.Stop()
    $totalSec = [math]::Round($ctx.Timer.Elapsed.TotalSeconds, 1)

    Write-Row '@@T 模块执行情况'
    Write-Row '@@TBL 模块 | 状态 | 耗时 | 行数 | 备注'
    foreach ($k in $ctx.Modules.Keys) {
        $m = $ctx.Modules[$k]
        $status = switch ($m.Status) { 'ok' { '完成' } 'fail' { '失败' } 'skip' { '跳过' } 'timeout' { '超时' } 'running' { '未完成' } default { $m.Status } }
        $note = if ($m.Error) { [string]$m.Error } else { '' }
        if ($note.Length -gt 50) { $note = $note.Substring(0, 50) + '…' }
        Write-Row "| $($m.Name) | $status | $([math]::Round($m.ms/1000,1)) s | $($m.lines) | $note |"
    }
    Write-Row ''
    Write-Row "总耗时 = $totalSec 秒"
    Write-Row ""

    # ---------------- 评分 ----------------
    Write-Row '@@T 综合评分'
    $scores = Get-ADScores -Facts $facts
    if ($scores.Count -gt 0) {
        Write-Row '@@TBL 维度 | 得分 | 评价'
        $sum = 0
        foreach ($k in $scores.Keys) {
            Write-Row "| $k | $($scores[$k]) | $(Get-ADVerdict $scores[$k]) |"
            $sum += $scores[$k]
        }
        $avg = [math]::Round($sum / $scores.Count, 0)
        Write-Row ''
        Write-Row "综合得分 = $avg / 100   等级 = $(Get-ADVerdict $avg)"
        Write-Row ''
        Write-Row '@@NOTE 该分数只作为趋势参考，不代表绝对性能。'
        Write-Row ''
        $facts['Scores'] = $scores
        $facts['ScoresAvg'] = $avg
    } else {
        Write-Row '（本次未取得足够的基准数据，无法评分）'
        Write-Row ''
    }

    # ---------------- 关键指标速览 ----------------
    Write-Row '@@T 关键指标速览'
    $kv = [ordered]@{
        'CPU' = $facts['CpuName']
        '物理/逻辑核心' = if ($facts['PhysicalCores']) { "$($facts['PhysicalCores']) / $($facts['LogicalCores'])" } else { $null }
        '内存总量' = if ($facts['MemTotalGb']) { "$($facts['MemTotalGb']) GB" } else { $null }
        '内存使用率' = if ($facts['MemUsedPct']) { "$($facts['MemUsedPct']) %" } else { $null }
        '系统盘剩余' = if ($facts['SysFreeGb']) { "$($facts['SysFreeGb']) GB" } else { $null }
        '磁盘顺序读' = if ($facts['DiskSeqReadMBps']) { "$($facts['DiskSeqReadMBps']) MB/s" } else { $null }
        '磁盘随机4K' = if ($facts['DiskRand4KIops']) { "$($facts['DiskRand4KIops']) IOPS" } else { $null }
        'GPU' = $facts['GpuName']
        'GPU 显存' = if ($facts['GpuVramMb']) { "$($facts['GpuVramMb']) MB" } else { $null }
        '网络丢包' = if ($facts['NetLossPct'] -ne $null) { "$($facts['NetLossPct']) %" } else { $null }
        '网络延迟' = if ($facts['NetNodeLatency']) { "$($facts['NetNodeLatency']) ms" } else { $null }
        '电池' = if ($facts['BatteryPct']) { "$($facts['BatteryPct']) %" } else { $null }
        '虚拟化' = if ($facts['VirtEnabled'] -ne $null) { if ($facts['VirtEnabled']) { '可用' } else { '不可用' } } else { $null }
        'Docker' = if ($facts['DockerOk'] -ne $null) { if ($facts['DockerOk']) { '运行中' } else { '未运行' } } else { $null }
        'hosts 哈希' = if ($facts['HostsHash']) { $facts['HostsHash'].Substring(0, [math]::Min(16, $facts['HostsHash'].Length)) + '…' } else { $null }
    }
    foreach ($k in $kv.Keys) {
        if ($kv[$k]) { Write-Row "$k = $($kv[$k])" }
    }
    Write-Row ''

    # ---------------- 环境胜任度 ----------------
    if ($facts['EnvScores']) {
        Write-Row '@@T 环境胜任度结论'
        Write-Row '@@TBL 环境 | 得分 | 结论'
        foreach ($k in $facts['EnvScores'].Keys) {
            $v = $facts['EnvScores'][$k]
            Write-Row "| $k | $v % | $(if ($v -ge 85) { '胜任' } elseif ($v -ge 60) { '勉强' } else { '不足' }) |"
        }
        Write-Row ''
    }

    # ---------------- 警告汇总 ----------------
    $warns = @($ctx.Warnings)
    foreach ($w in $warns) {
        if ($w -and -not $w.Trim()) { continue }
    }
    $allWarn = @($warns | Where-Object { $_ -and $_.Trim() } | Select-Object -Unique)
    Write-Row '@@T 问题汇总'
    if ($allWarn.Count -eq 0) {
        Write-Row '@@OK 未发现问题'
        Write-Row ''
    } else {
        Write-Row "共 $($allWarn.Count) 条需要关注："
        Write-Row ''
        $i = 0
        foreach ($w in $allWarn) {
            $i++
            Write-Row "  $i. $w"
        }
        Write-Row ''
        Write-Row '@@NOTE 建议按上面顺序**从上往下**处理，通常越靠前影响越大。'
        Write-Row ''
    }

    # ---------------- 建议 ----------------
    Write-Row '@@T 自动化建议'
    $tips = @()
    if ($facts['MemUsedPct'] -and $facts['MemUsedPct'] -gt 85) { $tips += '内存占用偏高，检查常驻后台程序或考虑加内存条' }
    if ($facts['SysFreeGb'] -and $facts['SysFreeGb'] -lt 20) { $tips += '系统盘剩余空间不足 20 GB，建议清理或迁移大文件' }
    if ($facts['DiskSeqReadMBps'] -and $facts['DiskSeqReadMBps'] -lt 150) { $tips += '磁盘速度偏低，若非机械盘请检查是否 SATA 线缆 / M.2 插槽 / 驱动问题' }
    if ($facts['NetLossPct'] -and $facts['NetLossPct'] -gt 3) { $tips += '丢包偏高，优先检查 WiFi 信号 / 路由器 / 网线' }
    if ($facts['VirtEnabled'] -eq $false) { $tips += 'BIOS 中开启 VT-x / AMD-V，否则 WSL2 与 Docker Desktop 无法用' }
    if ($facts['DockerOk'] -eq $false) { $tips += 'Docker Desktop 未运行，需要时手动启动；若要每次开机自动跑，请确认资源占用是否可接受' }
    if ($tips.Count -eq 0) {
        Write-Row '（无明显需优化项）'
    } else {
        $i = 0
        foreach ($t in $tips) { $i++; Write-Row "$i. $t" }
    }
    Write-Row ''
}
