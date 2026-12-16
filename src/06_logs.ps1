# ============================================================
#  模块 06 —— 系统日志 / 错误日志 / 软件日志
# ============================================================

function Get-ADEventSummary {
    param([string[]]$LogNames, [int]$HoursBack = 24, [int]$Top = 40)
    $since = (Get-Date).AddHours(-1 * $HoursBack)
    $out = [ordered]@{}
    foreach ($log in $LogNames) {
        $item = [ordered]@{
            Log = $log; Total = 0; Critical = 0; Error = 0; Warning = 0; Info = 0
            TopEvents = @(); ReadError = $null
        }
        try {
            $filtered = Get-WinEvent -FilterHashtable @{ LogName = $log; StartTime = $since } -ErrorAction Stop
            $item.Total = @($filtered).Count
            $item.Critical = @($filtered | Where-Object { $_.Level -eq 1 }).Count
            $item.Error    = @($filtered | Where-Object { $_.Level -eq 2 }).Count
            $item.Warning  = @($filtered | Where-Object { $_.Level -eq 3 }).Count
            $item.Info     = @($filtered | Where-Object { $_.Level -eq 4 -or $_.Level -eq 0 }).Count
            $item.TopEvents = @(
                $filtered | Where-Object { $_.Level -le 3 } |
                Group-Object -Property ProviderName, Id |
                Sort-Object Count -Descending |
                Select-Object -First $Top |
                ForEach-Object {
                    $g = $_.Group[0]
                    [pscustomobject]@{
                        Provider = $g.ProviderName
                        Id = $g.Id
                        Level = $g.LevelDisplayName
                        Count = $_.Count
                        LastTime = $g.TimeCreated
                        Message = ($g.Message -replace '\s+', ' ').Trim()
                        LogName = $log
                    }
                }
            )
        } catch [Exception] {
            $item.ReadError = $_.Exception.Message
        }
        $out[$log] = $item
    }
    return $out
}

function Get-ADLogTailStats {
    param([string]$Path, [int]$TailLines = 2000)
    $o = [pscustomobject]@{
        Path = $Path; Exists = $false; Size = 0; LastWrite = $null
        Lines = 0; ErrorHits = 0; WarnHits = 0; Sample = @(); Error = $null
    }
    try {
        if (-not (Test-Path -LiteralPath $Path)) { return $o }
        $o.Exists = $true
        $fi = Get-Item -LiteralPath $Path -ErrorAction SilentlyContinue
        if ($fi) {
            if ($fi.PSIsContainer) {
                $o.Size = 0
                $o.LastWrite = $fi.LastWriteTime
                $files = Get-ChildItem -LiteralPath $Path -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 3
                $o.Sample = @($files | ForEach-Object { "$($_.Name) ($(Convert-ADBytes $_.Length 1)) $($_.LastWriteTime.ToString('MM-dd HH:mm'))" })
                $o.Error = '（目录，已列出最近文件）'
                return $o
            }
            $o.Size = $fi.Length
            $o.LastWrite = $fi.LastWriteTime
            if ($fi.Length -gt 200MB) {
                $o.Error = '（文件过大，跳过内容统计）'
                return $o
            }
            $lines = Get-Content -LiteralPath $Path -Tail $TailLines -ErrorAction Stop
            $o.Lines = @($lines).Count
            $o.ErrorHits = @($lines | Select-String -Pattern '(?i)\b(error|fatal|exception|cannot|failed|denied|0x8007)' -ErrorAction SilentlyContinue).Count
            $o.WarnHits  = @($lines | Select-String -Pattern '(?i)\b(warn|deprecated|retry)' -ErrorAction SilentlyContinue).Count
            $tail = @($lines | Select-String -Pattern '(?i)\b(error|fatal|exception|failed|denied)' -ErrorAction SilentlyContinue | Select-Object -Last 3 | ForEach-Object { $_.Line.Trim() })
            $o.Sample = $tail
        }
    } catch {
        $o.Error = $_.Exception.Message
    }
    return $o
}

function Invoke-ADModule-Logs {
    param($Cfg)
    $lc = @{}
    if ($Cfg.LogsConfig) { $lc = $Cfg.LogsConfig }
    $hours = if ($lc.EventHoursBack) { [int]$lc.EventHoursBack } else { 24 }
    $top = if ($lc.TopErrorCount) { [int]$lc.TopErrorCount } else { 40 }
    $logs = @('System','Application')
    if ($lc.EventLogNames) { $logs = $lc.EventLogNames }

    # ---------------- 事件日志 ----------------
    Write-Row "@@T 事件日志统计 (最近 $hours 小时)"
    $sum = Get-ADEventSummary -LogNames $logs -HoursBack $hours -Top 15
    Write-Row '@@TBL 日志 | 总数 | 严重 | 错误 | 警告 | 信息 | 状态'
    foreach ($k in $sum.Keys) {
        $s = $sum[$k]
        $status = if ($s.ReadError) { '读取受限' } else { '正常' }
        Write-Row "| $($s.Log) | $($s.Total) | $($s.Critical) | $($s.Error) | $($s.Warning) | $($s.Info) | $status |"
    }
    Write-Row ''

    $totalErrors = 0
    foreach ($k in $sum.Keys) {
        $s = $sum[$k]
        if ($s.Critical -gt 0) {
            Write-Row "@@WARN $($s.Log) 中有 $($s.Critical) 条严重事件"
            $totalErrors += $s.Critical
        }
        if ($s.Error -gt 20) {
            Write-Row "@@WARN $($s.Log) 中错误事件 $($s.Error) 条，偏多"
            $totalErrors += $s.Error
        }
    }
    if ($totalErrors -gt 0) { Write-Row '' }

    # 每条日志的 TOP 事件
    foreach ($k in $sum.Keys) {
        $s = $sum[$k]
        if ($s.TopEvents.Count -eq 0) { continue }
        Write-Row "@@T $($s.Log) — 高频事件"
        Write-Row '@@TBL 级别 | 来源 | 事件ID | 次数 | 最近时间 | 摘要'
        foreach ($e in $s.TopEvents) {
            $msg = [string]$e.Message
            if ($msg.Length -gt 110) { $msg = $msg.Substring(0, 110) + '…' }
            $msg = $msg -replace '\|', '/'
            Write-Row "| $($e.Level) | $($e.Provider) | $($e.Id) | $($e.Count) | $($e.LastTime.ToString('MM-dd HH:mm')) | $msg |"
        }
        Write-Row ''
    }

    # ---------------- 开关机 / 崩溃 ----------------
    Write-Row '@@T 异常关机与蓝屏 (最近 7 天)'
    try {
        $since = (Get-Date).AddDays(-7)
        $crash = Get-WinEvent -FilterHashtable @{
            LogName = 'System'
            Id = 41,1001,6008,6005,6006,1074,109,42
            StartTime = $since
        } -ErrorAction SilentlyContinue
        if ($crash) {
            Write-Row '@@TBL 时间 | 事件ID | 说明'
            foreach ($c in ($crash | Sort-Object TimeCreated -Descending | Select-Object -First 25)) {
                $desc = switch ($c.Id) {
                    41   { '系统未正常关机而重启(断电/死机)' }
                    1001 { '蓝屏 BugCheck' }
                    6008 { '意外关机' }
                    6005 { '事件日志服务启动' }
                    6006 { '事件日志服务停止' }
                    1074 { '计划内关机/重启' }
                    109  { '内核触发的关机' }
                    42   { '进入睡眠' }
                    default { "$($c.Id)" }
                }
                $msg = ''
                if ($c.Id -eq 1001) { $msg = ($c.Message -replace '\s+', ' '); if ($msg.Length -gt 120) { $msg = $msg.Substring(0, 120) } }
                Write-Row "| $($c.TimeCreated.ToString('MM-dd HH:mm:ss')) | $($c.Id) | $desc $msg |"
            }
            Write-Row ''
            $bsod = @($crash | Where-Object { $_.Id -eq 1001 -or $_.Id -eq 41 })
            if ($bsod.Count -gt 0) {
                Write-Row "@@WARN 最近 7 天出现 $($bsod.Count) 次蓝屏/异常重启"
                Write-Row ''
            }
        } else {
            Write-Row '@@OK 最近 7 天无异常关机记录'
            Write-Row ''
        }
        # 内存转储
        $dmp = Get-ChildItem "$env:SystemRoot\Minidump" -Filter '*.dmp' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 5
        if ($dmp) {
            Write-Row '@@TBL 转储文件 | 大小 | 时间'
            foreach ($d in $dmp) { Write-Row "| $($d.Name) | $(Convert-ADBytes $d.Length 1) | $($d.LastWriteTime.ToString('MM-dd HH:mm')) |" }
            Write-Row ''
            Write-Row "@@NOTE Minidump 目录有 $(@(Get-ChildItem "$env:SystemRoot\Minidump" -ErrorAction SilentlyContinue).Count) 个转储文件"
            Write-Row ''
        }
    } catch {
        Write-Row "（崩溃日志读取失败: $($_.Exception.Message)）"
        Write-Row ''
    }

    # ---------------- 应用崩溃 ----------------
    Write-Row '@@T 应用崩溃与挂起 (最近 7 天)'
    try {
        $appc = Get-WinEvent -FilterHashtable @{ LogName = 'Application'; Id = 1000,1001,1002; StartTime = (Get-Date).AddDays(-7) } -ErrorAction SilentlyContinue
        if ($appc) {
            $grouped = $appc | Group-Object { 
                $m = ($_.Message -split "`r?`n")[0]
                if ($m -match '^([^,]+),') { $Matches[1].Trim() } else { 'unknown' }
            } | Sort-Object Count -Descending | Select-Object -First 12
            Write-Row '@@TBL 应用 | 崩溃次数 | 最近时间'
            foreach ($g in $grouped) {
                $last = ($g.Group | Sort-Object TimeCreated -Descending | Select-Object -First 1).TimeCreated
                Write-Row "| $($g.Name) | $($g.Count) | $($last.ToString('MM-dd HH:mm')) |"
            }
            Write-Row ''
            $freq = $grouped | Where-Object { $_.Count -ge 5 }
            foreach ($f in $freq) {
                Write-Row "@@WARN $($f.Name) 最近 7 天崩溃 $($f.Count) 次"
                Write-Row ''
            }
        } else {
            Write-Row '@@OK 最近 7 天无应用崩溃记录'
            Write-Row ''
        }
    } catch {
        Write-Row "（应用崩溃读取失败: $($_.Exception.Message)）"
        Write-Row ''
    }

    # ---------------- 软件日志文件 ----------------
    Write-Row '@@T 软件日志文件扫描'
    $dirs = @()
    if ($lc.SoftwareLogDirs) { $dirs = $lc.SoftwareLogDirs }
    $tailLines = if ($lc.MaxTailLines) { [int]$lc.MaxTailLines } else { 2000 }
    $found = 0
    Write-Row '@@TBL 日志 | 大小 | 最后修改 | 错误行数 | 警告行数 | 备注'
    foreach ($d in $dirs) {
        $dp = Resolve-ADPath $d
        if (-not $dp -or $dp -match '[\*\?]') {
            # 支持通配符的目录
            try {
                $globbed = Get-Item -Path $dp -ErrorAction SilentlyContinue
                foreach ($g in $globbed) {
                    if ($g.PSIsContainer) {
                        $files = Get-ChildItem -LiteralPath $g.FullName -Recurse -File -Include '*.log','*.txt' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 2
                        foreach ($f in $files) {
                            $s = Get-ADLogTailStats -Path $f.FullName -TailLines $tailLines
                            Write-Row "| $($f.FullName.Replace($env:USERPROFILE,'~')) | $(Convert-ADBytes $s.Size 1) | $(if ($s.LastWrite) { $s.LastWrite.ToString('MM-dd HH:mm') } else { '-' }) | $($s.ErrorHits) | $($s.WarnHits) | |"
                            $found++
                        }
                    }
                }
            } catch { }
            continue
        }
        if (-not (Test-Path -LiteralPath $dp)) { continue }
        $item = Get-Item -LiteralPath $dp -ErrorAction SilentlyContinue
        if ($item.PSIsContainer) {
            $files = Get-ChildItem -LiteralPath $dp -Recurse -File -Include '*.log','*.txt','*.jsonl' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 2
            foreach ($f in $files) {
                $s = Get-ADLogTailStats -Path $f.FullName -TailLines $tailLines
                Write-Row "| $($f.FullName.Replace($env:USERPROFILE,'~')) | $(Convert-ADBytes $s.Size 1) | $(if ($s.LastWrite) { $s.LastWrite.ToString('MM-dd HH:mm') } else { '-' }) | $($s.ErrorHits) | $($s.WarnHits) | |"
                $found++
            }
        } else {
            $s = Get-ADLogTailStats -Path $dp -TailLines $tailLines
            Write-Row "| $($dp.Replace($env:USERPROFILE,'~')) | $(Convert-ADBytes $s.Size 1) | $(if ($s.LastWrite) { $s.LastWrite.ToString('MM-dd HH:mm') } else { '-' }) | $($s.ErrorHits) | $($s.WarnHits) | $($s.Error) |"
            $found++
        }
    }
    Write-Row ''
    if ($found -eq 0) {
        Write-Row '@@NOTE 未发现配置范围内的软件日志（对应软件可能未安装或未产生日志）'
        Write-Row ''
    }

    # ---------------- 关键系统日志 ----------------
    Write-Row '@@T 系统关键日志文件'
    $extra = @()
    if ($lc.ExtraFiles) { $extra = $lc.ExtraFiles }
    Write-Row '@@TBL 文件 | 大小 | 最后修改 | 状态'
    foreach ($x in $extra) {
        $xp = Resolve-ADPath $x
        # 兼容 SystemRoot 偶尔为空的场景
        if ($xp -match '^\\Logs') { $xp = Join-Path $env:SystemRoot $xp.TrimStart('\') }
        if (Test-Path -LiteralPath $xp) {
            $it = Get-Item -LiteralPath $xp -ErrorAction SilentlyContinue
            if ($it -and $it.PSIsContainer) {
                $n = @(Get-ChildItem -LiteralPath $xp -File -ErrorAction SilentlyContinue).Count
                Write-Row "| $($it.Name)\ | $n 个文件 | $($it.LastWriteTime.ToString('MM-dd HH:mm')) | 存在 |"
            } elseif ($it) {
                Write-Row "| $($it.Name) | $(Convert-ADBytes $it.Length 1) | $($it.LastWriteTime.ToString('MM-dd HH:mm')) | 存在 |"
            }
        } else {
            Write-Row "| $(Split-Path $x -Leaf) | - | - | 不存在 |"
        }
    }
    Write-Row ''

    # ---------------- CBS 摘要 ----------------
    Write-Row '@@T 组件存储 (CBS) 摘要'
    try {
        $cbs = Join-Path $env:SystemRoot 'Logs\CBS\CBS.log'
        if (Test-Path -LiteralPath $cbs) {
            $fi = Get-Item $cbs
            Write-Row "CBS.log 大小 = $(Convert-ADBytes $fi.Length 1)   最后修改 = $($fi.LastWriteTime.ToString('yyyy-MM-dd HH:mm'))"
            if ($fi.Length -lt 150MB) {
                $errs = Get-Content -LiteralPath $cbs -Tail 5000 -ErrorAction SilentlyContinue | Select-String -Pattern '(?i)(failed|error|corrupt|repair)' -ErrorAction SilentlyContinue
                Write-Row "最近 5000 行中错误关键词命中 = $(@($errs).Count)"
                if (@($errs).Count -gt 0) {
                    Write-Row '@@TBL 匹配行(前 5 条)'
                    foreach ($e in ($errs | Select-Object -First 5)) { Write-Row "| $($e.Line.Trim()) |" }
                    Write-Row ''
                }
            } else {
                Write-Row '@@NOTE CBS.log 过大，已跳过内容分析'
                Write-Row ''
            }
        }
    } catch {
        Write-Row "（CBS 读取失败: $($_.Exception.Message)）"
        Write-Row ''
    }

    # ---------------- WER ----------------
    Write-Row '@@T Windows 错误报告 (WER)'
    try {
        $werDirs = @(
            (Join-Path $env:ProgramData 'Microsoft\Windows\WER\ReportArchive'),
            (Join-Path $env:ProgramData 'Microsoft\Windows\WER\ReportQueue'),
            (Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\WER\ReportArchive')
        )
        $total = 0
        $latest = @()
        foreach ($d in $werDirs) {
            if (Test-Path -LiteralPath $d) {
                $items = Get-ChildItem -LiteralPath $d -Directory -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 5
                $total += @(Get-ChildItem -LiteralPath $d -Directory -ErrorAction SilentlyContinue).Count
                $latest += $items
            }
        }
        Write-Row "WER 报告总数 = $total"
        if ($latest.Count -gt 0) {
            Write-Row '@@TBL 报告 | 时间'
            foreach ($l in ($latest | Sort-Object LastWriteTime -Descending | Select-Object -First 8)) {
                Write-Row "| $($l.Name) | $($l.LastWriteTime.ToString('MM-dd HH:mm')) |"
            }
            Write-Row ''
        }
        if ($total -gt 20) {
            Write-Row "@@WARN WER 报告累计 $total 份，说明崩溃/错误频繁"
            Write-Row ''
        }
    } catch { }
}
