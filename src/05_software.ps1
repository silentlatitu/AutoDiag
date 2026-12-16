# ============================================================
#  模块 05 —— 软件与进程状态
#  重要软件运行状态 · 进程 TOP · 服务健康 · 已安装程序
# ============================================================

function Invoke-ADModule-Software {
    param($Cfg)

    # ---------------- 重要软件进程 ----------------
    Write-Row '@@T 重要软件运行状态'
    $procs = @{}
    try {
        Get-Process -ErrorAction SilentlyContinue | ForEach-Object {
            $k = $_.ProcessName.ToLower()
            if (-not $procs.ContainsKey($k)) { $procs[$k] = @() }
            $procs[$k] += $_
        }
    } catch { }

    $watch = @(
        @{ Name = 'VS Code';         Match = 'Code' },
        @{ Name = 'VS Code 服务端';  Match = 'code\-server|node' },
        @{ Name = 'Visual Studio';   Match = 'devenv' },
        @{ Name = 'MSBuild';         Match = 'MSBuild' },
        @{ Name = 'VirtualBox';      Match = 'VirtualBox|VBoxSVC' },
        @{ Name = 'WSL (vmmem)';     Match = 'vmmem|wsl' },
        @{ Name = 'CPU-Z';           Match = 'cpuz' },
        @{ Name = 'DSH';             Match = 'DeepSeek Harness|dsh' },
        @{ Name = 'Qwen';            Match = 'qwen' },
        @{ Name = 'WPS';             Match = 'wps|et|wpp|ksomisc' },
        @{ Name = 'Docker Desktop';  Match = 'Docker Desktop|com\.docker' },
        @{ Name = 'Git';             Match = 'git' },
        @{ Name = 'Notepad++';       Match = 'notepad\+\+' },
        @{ Name = '浏览器';          Match = 'chrome|msedge|firefox|brave' },
        @{ Name = '终端';            Match = 'WindowsTerminal|powershell|pwsh|cmd' },
        @{ Name = '火绒';            Match = 'Hips|HRSword' },
        @{ Name = 'Explorer';        Match = 'explorer' }
    )
    Write-Row '@@TBL 软件 | 状态 | 进程数 | 内存合计 | PID | 启动时刻'
    foreach ($w in $watch) {
        $hits = @()
        foreach ($k in $procs.Keys) {
            if ($k -match $w.Match) { $hits += $procs[$k] }
        }
        if ($hits.Count -gt 0) {
            $memSum = ($hits | Measure-Object -Property WorkingSet64 -Sum).Sum
            $pids = ($hits | Select-Object -First 4 | ForEach-Object { $_.Id }) -join ','
            # 安全取最早启动时刻: 系统进程无权限访问 StartTime 会抛错
            $st = '受限'
            try {
                $best = $null
                foreach ($hp in $hits) {
                    try {
                        if ($hp.StartTime) {
                            if ($null -eq $best -or $hp.StartTime -lt $best) { $best = $hp.StartTime }
                        }
                    } catch { }
                }
                if ($best) { $st = $best.ToString('HH:mm:ss') }
            } catch { $st = '受限' }
            Write-Row "| $($w.Name) | 运行中 | $($hits.Count) | $(Convert-ADBytes $memSum 1) | $pids | $st |"
        } else {
            Write-Row "| $($w.Name) | 未运行 | 0 | - | - | - |"
        }
    }
    Write-Row ''

    # ---------------- 资源占用 TOP ----------------
    Write-Row '@@T 资源占用 TOP'
    try {
        $all = Get-Process -ErrorAction SilentlyContinue
        Write-Row '@@T 内存占用 TOP 15'
        Write-Row '@@TBL 进程 | PID | 内存 | 启动时刻 | 路径'
        foreach ($p in ($all | Sort-Object WorkingSet64 -Descending | Select-Object -First 15)) {
            $st = '-'; try { if ($p.StartTime) { $st = $p.StartTime.ToString('MM-dd HH:mm') } } catch { $st = '受限' }
            $path = '-'; try { $path = $p.Path } catch { }
            Write-Row "| $($p.ProcessName) | $($p.Id) | $(Convert-ADBytes $p.WorkingSet64 1) | $st | $path |"
        }
        Write-Row ''

        # CPU 时间累计
        Write-Row '@@T CPU 累计时间 TOP 12'
        Write-Row '@@TBL 进程 | PID | CPU 时间 | 线程 | 句柄 | 峰值内存'
        # 先取 CPU 秒数再排序: 没有 CPU 属性的进程(系统进程)访问会抛错
        $cpuList = @()
        foreach ($pp in $all) {
            $csec = -1.0
            try { if ($null -ne $pp.CPU) { $csec = [double]$pp.CPU } } catch { $csec = -1.0 }
            $cpuList += [pscustomobject]@{ Proc = $pp; CpuSec = $csec }
        }
        foreach ($item in ($cpuList | Where-Object { $_.CpuSec -ge 0 } | Sort-Object CpuSec -Descending | Select-Object -First 12)) {
            $p = $item.Proc
            $cpu = '00:00:00'
            try { $cpu = ('{0:hh\:mm\:ss}' -f [TimeSpan]::FromSeconds($item.CpuSec)) } catch { $cpu = '-' }
            $thr = '-'; $hnd = '-'; $peak = '-'
            try { if ($p.Threads) { $thr = $p.Threads.Count } } catch { }
            try { if ($p.HandleCount) { $hnd = $p.HandleCount } } catch { }
            try { if ($p.PeakWorkingSet64) { $peak = Convert-ADBytes $p.PeakWorkingSet64 1 } } catch { }
            Write-Row "| $($p.ProcessName) | $($p.Id) | $cpu | $thr | $hnd | $peak |"
        }
        Write-Row ''

        Write-Row "进程总数 = $(@($all).Count)"
        Write-Row ''
        if (@($all).Count -gt 400) {
            Write-Row "@@WARN 进程数 $(@($all).Count) 偏多，可能有残留或后台程序过多"
            Write-Row ''
        }
    } catch {
        Write-Row "（进程信息读取失败: $($_.Exception.Message)）"
        Write-Row ''
    }

    # ---------------- 无响应进程 ----------------
    Write-Row '@@T 无响应窗口进程'
    try {
        $hang = Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.Responding -eq $false -and $_.MainWindowHandle -ne 0 }
        if ($hang) {
            Write-Row '@@TBL 进程 | PID | 内存'
            foreach ($h in $hang) { Write-Row "| $($h.ProcessName) | $($h.Id) | $(Convert-ADBytes $h.WorkingSet64 1) |" }
            Write-Row ''
            Write-Row "@@WARN 有 $(@($hang).Count) 个进程无响应"
            Write-Row ''
        } else {
            Write-Row '@@OK 无无响应进程'
            Write-Row ''
        }
    } catch { }

    # ---------------- 服务状态 ----------------
    Write-Row '@@T 服务状态'
    try {
        $svcs = Get-Service -ErrorAction SilentlyContinue
        $byStatus = $svcs | Group-Object Status
        Write-Row '@@TBL 状态 | 数量'
        foreach ($g in $byStatus) { Write-Row "| $($g.Name) | $($g.Count) |" }
        Write-Row ''

        # 失败的服务(自动启动但未运行)
        $failed = $svcs | Where-Object { $_.StartType -eq 'Automatic' -and $_.Status -ne 'Running' }
        if ($failed) {
            Write-Row "@@T 自动启动但未运行的服务 ($(@($failed).Count))"
            Write-Row '@@TBL 服务 | 显示名 | 启动类型 | 状态'
            foreach ($f in ($failed | Select-Object -First 30)) {
                Write-Row "| $($f.Name) | $($f.DisplayName) | $($f.StartType) | $($f.Status) |"
            }
            Write-Row ''
        }

        # 配置好的服务规则
        Write-Row '@@T 关键服务期望状态'
        Write-Row '@@TBL 服务 | 说明 | 期望 | 实际 | 启动类型 | 判定'
        $sr = @()
        if ($Cfg.ServiceRules) { $sr = $Cfg.ServiceRules }
        foreach ($rule in $sr) {
            $s = $svcs | Where-Object { $_.Name -eq $rule.Name } | Select-Object -First 1
            if (-not $s) {
                if ($rule.Mode -eq 'Info') { continue }
                Write-Row "| $($rule.Name) | $($rule.Note) | $($rule.Expect) | 不存在 | - | 异常 |"
                Write-Row "@@WARN 服务 $($rule.Name) 不存在（$($rule.Note)）"
                Write-Row ''
                continue
            }
            $okS = ($s.Status.ToString() -eq [string]$rule.Expect)
            $verdict = if ($okS) { '正常' } else { '异常' }
            Write-Row "| $($s.Name) | $($rule.Note) | $($rule.Expect) | $($s.Status) | $($s.StartType) | $verdict |"
            if (-not $okS -and $rule.Mode -eq 'Strict') {
                Write-Row "@@WARN 服务 $($s.Name) 期望 $($rule.Expect)，实际 $($s.Status)"
                Write-Row ''
            }
        }
        Write-Row ''
    } catch {
        Write-Row "（服务信息读取失败: $($_.Exception.Message)）"
        Write-Row ''
    }

    # ---------------- 驱动 ----------------
    Write-Row '@@T 第三方驱动状态'
    try {
        $drv = Get-CimInstance Win32_SystemDriver -ErrorAction SilentlyContinue | Where-Object { $_.State -ne 'Running' -and $_.StartMode -eq 'Auto' }
        if ($drv) {
            Write-Row "@@TBL 驱动 | 状态 | 启动方式 | 路径"
            foreach ($d in ($drv | Select-Object -First 20)) {
                Write-Row "| $($d.Name) | $($d.State) | $($d.StartMode) | $($d.PathName) |"
            }
            Write-Row ''
            Write-Row "@@NOTE 有 $(@($drv).Count) 个自动启动驱动未运行"
            Write-Row ''
        }
    } catch { }

    # ---------------- 已安装程序 ----------------
    Write-Row '@@T 已安装程序'
    $keys = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )
    $apps = @()
    $readErrors = @()
    foreach ($k in $keys) {
        try {
            $items = Get-ItemProperty -Path $k -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName }
            foreach ($it in $items) {
                $sz = $null
                try {
                    if ($it.EstimatedSize) { $sz = [math]::Round([double]$it.EstimatedSize / 1024, 1) }
                } catch { }
                $apps += [pscustomobject]@{
                    Name = [string]$it.DisplayName
                    Version = $(try { [string]$it.DisplayVersion } catch { '' })
                    Publisher = $(try { [string]$it.Publisher } catch { '' })
                    InstallDate = $(try { [string]$it.InstallDate } catch { '' })
                    SizeMB = $sz
                }
            }
        } catch {
            $readErrors += "$k : $($_.Exception.Message)"
        }
    }
    $apps = @($apps | Sort-Object Name -Unique)
    Write-Row "已安装程序数 = $(@($apps).Count)"
    if (@($apps).Count -eq 0) {
        Write-Row '@@NOTE 读不到程序列表：注册表 Uninstall 项需要一定权限，非管理员可能为空。'
    }
    Write-Row ''
    $big = @($apps | Where-Object { $_.SizeMB -and $_.SizeMB -gt 500 } | Sort-Object SizeMB -Descending | Select-Object -First 15)
    if ($big.Count -gt 0) {
        Write-Row '@@T 体积最大的程序 (前 15)'
        Write-Row '@@TBL 名称 | 版本 | 厂商 | 体积(MB)'
        foreach ($b in $big) {
            Write-Row "| $($b.Name) | $($b.Version) | $($b.Publisher) | $($b.SizeMB) |"
        }
        Write-Row ''
    }
    $recent = @($apps | Where-Object { $_.InstallDate -match '^\d{8}$' } | Sort-Object { $_.InstallDate } -Descending | Select-Object -First 10)
    if ($recent.Count -gt 0) {
        Write-Row '@@T 最近安装的程序'
        Write-Row '@@TBL 名称 | 版本 | 安装日期'
        foreach ($r in $recent) {
            $d = "$($r.InstallDate.Substring(0,4))-$($r.InstallDate.Substring(4,2))-$($r.InstallDate.Substring(6,2))"
            Write-Row "| $($r.Name) | $($r.Version) | $d |"
        }
        Write-Row ''
    }

    # 常见的冲突/捆绑软件
    $conflicts = @($apps | Where-Object {
        $_.Name -match '(?i)(360安全|360杀毒|金山毒霸|腾讯电脑管家|百度卫士|2345|快压|驱动精灵|鲁大师)'
    })
    if ($conflicts.Count -gt 0) {
        Write-Row "@@WARN 存在可能与安全软件冲突/捆绑类程序 $(@($conflicts).Count) 个"
        foreach ($c in $conflicts) { Write-Row "         · $($c.Name) ($($c.Publisher))" }
        Write-Row ''
    }
    $av = @($apps | Where-Object { $_.Name -match '(?i)(火绒|Huorong|Defender|Norton|Kaspersky|McAfee|Avast|ESET|Bitdefender|360|腾讯电脑管家|金山毒霸)' })
    if ($av.Count -gt 1) {
        Write-Row "@@WARN 检测到多款安全软件，同时开启可能互相冲突：$(($av | ForEach-Object { $_.Name }) -join ' / ')"
        Write-Row ''
    }
}
