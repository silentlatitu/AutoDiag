# ============================================================
#  模块 10 —— 深度补充检测
#  覆盖参考脚本里价值高、但原 AutoDiag 未包含的项：
#    时间同步 / 电源与电池 / 系统还原 / 组策略 / 证书 /
#    计划任务 / Windows 功能 / 字体 / 区域 / 用户登录历史 /
#    网络缓存(ARP/DNS) / 文件关联 / 启动配置 / 组件服务(COM)
# ============================================================

function Invoke-ADModule-DeepExtra {
    param($Cfg)

    # ==================== 时间同步 ====================
    Write-Row '@@T 时间同步 (NTP)'
    try {
        $t = & w32tm /query /status 2>&1 | Out-String
        if ($t -match 'Source') {
            foreach ($l in ($t -split "`r?`n")) {
                $s = $l.Trim()
                if ($s -and $s -match '(Source|Stratum|Last|Offset|Poll|Root|Reference)') { Write-Row "  $s" }
            }
        } else {
            Write-Row '  （w32tm 无输出，时间服务可能未运行）'
        }
        $w = Get-Service W32Time -ErrorAction SilentlyContinue
        if ($w) { Write-Row "  时间服务 = $($w.Status) / $($w.StartType)" }
        $cfg = & w32tm /query /configuration 2>&1 | Out-String
        $ntp = [regex]::Match($cfg, '(?im)^\s*NtpServer:\s*(.+)$')
        if ($ntp.Success) { Write-Row "  NTP 服务器 = $($ntp.Groups[1].Value.Trim())" }
        $tz = $null
        try { $tz = Get-TimeZone } catch { }
        if ($tz) { Write-Row "  时区 = $($tz.Id) ($($tz.DisplayName))" }
    } catch {
        Write-Row "（时间同步检测失败: $($_.Exception.Message)）"
    }
    Write-Row ''

    # ==================== 电源与电池 ====================
    Write-Row '@@T 电源与睡眠'
    try {
        $plan = & powercfg /getactivescheme 2>&1 | Out-String
        if ($plan) { foreach ($l in ($plan -split "`r?`n")) { if ($l.Trim()) { Write-Row "  $($l.Trim())" } } }
    } catch { }
    try {
        $a = & powercfg /a 2>&1 | Out-String
        $supported = @()
        if ($a -match '待机 \(S3\)|Standby \(S3\)') { $supported += 'S3' }
        if ($a -match '休眠|Hibernate') { $supported += '休眠' }
        if ($a -match '快速启动|Fast Startup') { $supported += '快速启动' }
        if ($a -match '待机 \(S0 低电量待机\)|S0 Low Power Idle') { $supported += 'S0 现代待机' }
        Write-Row "  可用睡眠状态 = $(if ($supported) { $supported -join ', ' } else { '未知' })"
    } catch { }
    try {
        $bat = Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($bat) {
            $full = Get-CimInstance -Namespace 'root\wmi' -ClassName BatteryFullChargedCapacity -ErrorAction SilentlyContinue
            $des = Get-CimInstance -Namespace 'root\wmi' -ClassName BatteryStaticData -ErrorAction SilentlyContinue
            if ($full -and $des) {
                $f = [double]$full[0].FullChargedCapacity
                $d = [double]$des[0].DesignedCapacity
                if ($d -gt 0) {
                    $wear = [math]::Round((1 - ($f / $d)) * 100, 1)
                    Write-Row "  电池设计容量 = $([int]$d) mWh   当前满充 = $([int]$f) mWh"
                    Write-Row "  电池损耗 = $wear %"
                    if ($wear -gt 25) { Write-Row "@@WARN 电池损耗 ${wear}%，容量衰减明显" }
                }
            }
            Write-Row "  当前电量 = $($bat.EstimatedChargeRemaining) %"
        } else {
            Write-Row '  （无电池，台式机可忽略）'
        }
    } catch { }
    Write-Row ''

    # ==================== 系统还原 ====================
    Write-Row '@@T 系统还原点'
    try {
        $sr = Get-ComputerRestorePoint -ErrorAction SilentlyContinue
        if ($sr) {
            Write-Row '@@TBL 序号 | 描述 | 创建时间 | 类型'
            foreach ($r in ($sr | Select-Object -Last 8)) {
                Write-Row "| $($r.SequenceNumber) | $($r.Description) | $($r.ConvertToDateTime($r.CreationTime)) | $($r.RestorePointType) |"
            }
            Write-Row ''
            Write-Row "  共 $($sr.Count) 个还原点"
        } else {
            Write-Row '  （没有系统还原点，或系统保护已关闭）'
        }
        $srOn = & vssadmin list shadowstorage 2>&1 | Out-String
        if ($srOn -match 'Used|已用') {
            foreach ($l in ($srOn -split "`r?`n")) {
                if ($l.Trim() -and $l -match '(Used|Allocated|Maximum|已用|已分配|最大)') { Write-Row "  $($l.Trim())" }
            }
        }
    } catch {
        Write-Row '（需要管理员权限才能读取还原点）'
    }
    Write-Row ''

    # ==================== 组策略 ====================
    Write-Row '@@T 组策略 / 本地策略'
    try {
        $gp = & gpresult /r /scope:computer 2>&1 | Out-String
        if ($gp -match '已应用|Applied') {
            $inSec = $false
            $cnt = 0
            foreach ($l in ($gp -split "`r?`n")) {
                $s = $l.Trim()
                if ($s -match '已应用的组策略对象|Applied Group Policy Objects') { $inSec = $true; continue }
                if ($inSec) {
                    if (-not $s -or $s -match '^-----|^下列|^The following') { break }
                    Write-Row "  · $s"
                    $cnt++
                    if ($cnt -ge 8) { break }
                }
            }
        } else {
            Write-Row '  （未检测到已应用的组策略对象）'
        }
        # 密码策略
        $sec = & net accounts 2>&1 | Out-String
        if ($sec) {
            foreach ($l in ($sec -split "`r?`n")) {
                $s = $l.Trim()
                if ($s -match '(密码|锁定|Password|Lockout)') { Write-Row "  $s" }
            }
        }
    } catch { }
    Write-Row ''

    # ==================== 证书存储 ====================
    Write-Row '@@T 证书存储'
    try {
        $roots = Get-ChildItem Cert:\LocalMachine\Root -ErrorAction SilentlyContinue
        $my = Get-ChildItem Cert:\LocalMachine\My -ErrorAction SilentlyContinue
        Write-Row "  受信任根证书 = $(@($roots).Count) 个"
        Write-Row "  个人证书 = $(@($my).Count) 个"
        $expiring = @($my | Where-Object { $_.NotAfter -lt (Get-Date).AddDays(60) -and $_.NotAfter -gt (Get-Date) })
        $expired = @($my | Where-Object { $_.NotAfter -lt (Get-Date) })
        if ($expired.Count -gt 0) {
            Write-Row "@@WARN 有 $($expired.Count) 个个人证书已过期"
        }
        if ($expiring.Count -gt 0) {
            Write-Row "@@WARN 有 $($expiring.Count) 个个人证书 60 天内过期"
            Write-Row '@@TBL 主题 | 到期时间'
            foreach ($e in ($expiring | Select-Object -First 5)) {
                Write-Row "| $($e.Subject) | $($e.NotAfter.ToString('yyyy-MM-dd')) |"
            }
            Write-Row ''
        }
    } catch { }
    Write-Row ''

    # ==================== 计划任务 ====================
    Write-Row '@@T 计划任务概况'
    try {
        $tasks = Get-ScheduledTask -ErrorAction SilentlyContinue
        if ($tasks) {
            $run = @($tasks | Where-Object { $_.State -eq 'Running' }).Count
            $ready = @($tasks | Where-Object { $_.State -eq 'Ready' }).Count
            $dis = @($tasks | Where-Object { $_.State -eq 'Disabled' }).Count
            Write-Row "  总数 = $(@($tasks).Count)   运行中 = $run   就绪 = $ready   已禁用 = $dis"
            # 最近失败的任务
            $failed = @()
            foreach ($t in ($tasks | Where-Object { $_.State -eq 'Ready' } | Select-Object -First 200)) {
                try {
                    $info = Get-ScheduledTaskInfo -TaskName $t.TaskName -TaskPath $t.TaskPath -ErrorAction SilentlyContinue
                    if ($info -and $info.LastTaskResult -ne 0 -and $info.LastTaskResult -ne 267011) {
                        $failed += [pscustomobject]@{ Name = $t.TaskName; Result = $info.LastTaskResult; Last = $info.LastRunTime }
                    }
                } catch { }
            }
            if ($failed.Count -gt 0) {
                Write-Row "@@WARN 有 $($failed.Count) 个计划任务上次执行失败"
                Write-Row '@@TBL 任务 | 返回码 | 上次运行'
                foreach ($f in ($failed | Select-Object -First 10)) {
                    Write-Row "| $($f.Name) | $('0x{0:X}' -f $f.Result) | $($f.Last) |"
                }
                Write-Row ''
            }
        }
    } catch {
        Write-Row '（计划任务读取受限）'
    }
    Write-Row ''

    # ==================== Windows 功能 ====================
    Write-Row '@@T Windows 可选功能 (已启用)'
    try {
        $feat = Get-WindowsOptionalFeature -Online -ErrorAction Stop | Where-Object { $_.State -eq 'Enabled' }
        if ($feat) {
            $names = @($feat | ForEach-Object { $_.FeatureName } | Sort-Object)
            Write-Row "  已启用 = $(@($names).Count) 项"
            $important = @(
                'Microsoft-Hyper-V-All','VirtualMachinePlatform','Microsoft-Windows-Subsystem-Linux',
                'Containers','Microsoft-Windows-Sandbox-Client','NetFx3','NetFx4-AdvSrvs',
                'IIS-WebServer','SMB1Protocol','Microsoft-Hyper-V-Hypervisor'
            )
            $hit = @($names | Where-Object { $important -contains $_ })
            if ($hit.Count -gt 0) {
                Write-Row '@@TBL 关键功能 | 状态'
                foreach ($h in $hit) { Write-Row "| $h | 已启用 |" }
                Write-Row ''
            }
        }
    } catch {
        Write-Row '（需要管理员权限读取可选功能）'
    }
    Write-Row ''

    # ==================== 字体 ====================
    Write-Row '@@T 已安装字体'
    try {
        $fonts = Get-ChildItem "$env:SystemRoot\Fonts" -Include '*.ttf','*.otf','*.ttc' -ErrorAction SilentlyContinue
        Write-Row "  字体文件数 = $(@($fonts).Count)"
        $reg = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Fonts' -ErrorAction SilentlyContinue
        if ($reg) {
            $cnt = @($reg.PSObject.Properties | Where-Object { $_.Name -notlike 'PS*' }).Count
            Write-Row "  注册字体条目 = $cnt"
        }
    } catch { }
    Write-Row ''

    # ==================== 区域设置 ====================
    Write-Row '@@T 区域与语言'
    try {
        $cul = Get-Culture
        $ui = Get-UICulture
        Write-Row "  区域 = $($cul.Name) ($($cul.DisplayName))"
        Write-Row "  界面语言 = $($ui.Name) ($($ui.DisplayName))"
        $fmt = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
        if ($fmt) {
            Write-Row "  系统语言 = $($fmt.Locale)"
            Write-Row "  MUI 语言 = $(($fmt.MUILanguages) -join ', ')"
        }
        Write-Row "  小数符号 = '$($cul.NumberFormat.NumberDecimalSeparator)'   货币 = '$($cul.NumberFormat.CurrencySymbol)'"
        Write-Row "  短日期 = $($cul.DateTimeFormat.ShortDatePattern)   长日期 = $($cul.DateTimeFormat.LongDatePattern)"
    } catch { }
    Write-Row ''

    # ==================== 用户登录历史 ====================
    Write-Row '@@T 用户登录历史 (最近 7 天)'
    try {
        $logon = Get-WinEvent -FilterHashtable @{
            LogName = 'Security'; Id = 4624, 4634, 4625; StartTime = (Get-Date).AddDays(-7)
        } -MaxEvents 200 -ErrorAction Stop
        if ($logon) {
            $ok = @($logon | Where-Object { $_.Id -eq 4624 }).Count
            $fail = @($logon | Where-Object { $_.Id -eq 4625 }).Count
            Write-Row "  成功登录 = $ok 次   失败登录 = $fail 次"
            if ($fail -gt 10) { Write-Row "@@WARN 失败登录 $fail 次，可能有人在试密码" }
            $failEvents = @($logon | Where-Object { $_.Id -eq 4625 } | Select-Object -First 5)
            if ($failEvents.Count -gt 0) {
                Write-Row '@@TBL 失败登录时间 | 账户'
                foreach ($e in $failEvents) {
                    $acct = ''
                    try {
                        $x = [xml]$e.ToXml()
                        $d = $x.Event.EventData.Data | Where-Object { $_.Name -eq 'TargetUserName' } | Select-Object -First 1
                        if ($d) { $acct = $d.'#text' }
                    } catch { }
                    Write-Row "| $($e.TimeCreated.ToString('MM-dd HH:mm:ss')) | $acct |"
                }
                Write-Row ''
            }
        } else {
            Write-Row '  （无登录记录）'
        }
    } catch {
        Write-Row '  （需要管理员权限读取安全日志）'
    }
    Write-Row ''

    # ==================== 网络缓存 ====================
    Write-Row '@@T ARP 表'
    try {
        $arp = Get-NetNeighbor -ErrorAction SilentlyContinue | Where-Object { $_.State -ne 'Unreachable' -and $_.LinkLayerAddress }
        if ($arp) {
            Write-Row '@@TBL IP | MAC | 状态 | 接口'
            foreach ($a in ($arp | Select-Object -First 20)) {
                Write-Row "| $($a.IPAddress) | $($a.LinkLayerAddress) | $($a.State) | $($a.InterfaceAlias) |"
            }
            Write-Row ''
            Write-Row "  共 $(@($arp).Count) 条 ARP 记录"
        }
    } catch { }
    Write-Row ''

    Write-Row '@@T DNS 缓存 (前 20 条)'
    try {
        $dns = Get-DnsClientCache -ErrorAction SilentlyContinue | Select-Object -First 20
        if ($dns) {
            Write-Row '@@TBL 域名 | 类型 | 数据 | TTL'
            foreach ($d in $dns) {
                Write-Row "| $($d.Entry) | $($d.Type) | $($d.Data) | $($d.TimeToLive) |"
            }
            Write-Row ''
        } else {
            Write-Row '  （DNS 缓存为空）'
        }
    } catch { }
    Write-Row ''

    # ==================== 启动配置 ====================
    Write-Row '@@T 启动配置 (BCD)'
    try {
        $bcd = & bcdedit /enum 2>&1 | Out-String
        if ($bcd -match 'identifier|标识符') {
            $cur = [regex]::Match($bcd, '(?im)^\s*(identifier|标识符)\s+(\{.+\})')
            if ($cur.Success) { Write-Row "  当前启动项 = $($cur.Groups[2].Value)" }
            $to = [regex]::Match($bcd, '(?im)^\s*(timeout|超时)\s+(\d+)')
            if ($to.Success) { Write-Row "  启动菜单超时 = $($to.Groups[2].Value) 秒" }
            $fast = [regex]::Match($bcd, '(?im)^\s*(hypervisorlaunchtype)\s+(\w+)')
            if ($fast.Success) { Write-Row "  Hypervisor 启动 = $($fast.Groups[2].Value)" }
            $test = [regex]::Match($bcd, '(?im)^\s*(testsigning)\s+(\w+)')
            if ($test.Success) { Write-Row "  测试签名模式 = $($test.Groups[2].Value)" }
            $nokey = [regex]::Match($bcd, '(?im)^\s*(nointegritychecks)\s+(\w+)')
            if ($nokey.Success) {
                Write-Row "  完整性检查 = $($nokey.Groups[2].Value)"
                if ($nokey.Groups[2].Value -match 'Yes|是') {
                    Write-Row '@@WARN 启动时禁用了完整性检查'
                }
            }
        }
    } catch { }
    Write-Row ''

    # ==================== 组件服务 ====================
    Write-Row '@@T 组件服务 (DCOM)'
    try {
        $com = Get-Service -Name 'DcomLaunch','RpcSs','RpcEptMapper' -ErrorAction SilentlyContinue
        if ($com) {
            Write-Row '@@TBL 服务 | 状态 | 启动类型'
            foreach ($c in $com) { Write-Row "| $($c.Name) | $($c.Status) | $($c.StartType) |" }
            Write-Row ''
        }
    } catch { }
    Write-Row ''

    # ==================== 文件关联劫持 ====================
    Write-Row '@@T 关键文件关联检查'
    $assoc = @(
        @{ Ext = '.exe'; Key = 'HKCR:\exefile\shell\open\command' },
        @{ Ext = '.bat'; Key = 'HKCR:\batfile\shell\open\command' },
        @{ Ext = '.cmd'; Key = 'HKCR:\cmdfile\shell\open\command' },
        @{ Ext = '.txt'; Key = 'HKCR:\txtfile\shell\open\command' },
        @{ Ext = '.reg'; Key = 'HKCR:\regfile\shell\open\command' }
    )
    $bad = @()
    foreach ($a in $assoc) {
        try {
            $tmp = 'Registry::HKEY_CLASSES_ROOT\' + ($a.Key -replace '^HKCR:\\', '')
            $v = (Get-ItemProperty -Path $tmp -Name '(default)' -ErrorAction SilentlyContinue).'(default)'
            if ($v) {
                $susp = $v -match '(?i)(temp|appdata|users\\public|programdata\\)'
                Write-Row "  $($a.Ext) → $v"
                if ($susp) { $bad += "$($a.Ext) 指向可疑路径: $v" }
            }
        } catch { }
    }
    if ($bad.Count -gt 0) {
        foreach ($b in $bad) { Write-Row "@@WARN $b" }
    }
    Write-Row ''

    # ==================== 共享与远程 ====================
    Write-Row '@@T 网络共享'
    try {
        $shares = Get-SmbShare -ErrorAction SilentlyContinue
        if ($shares) {
            $custom = @($shares | Where-Object { $_.Name -notmatch '\$$' })
            Write-Row "  共享总数 = $(@($shares).Count)（含隐藏）   自定义共享 = $($custom.Count)"
            if ($custom.Count -gt 0) {
                Write-Row '@@TBL 共享名 | 路径 | 描述'
                foreach ($s in $custom) { Write-Row "| $($s.Name) | $($s.Path) | $($s.Description) |" }
                Write-Row ''
            }
        }
    } catch { }
    Write-Row ''

    # ==================== 磁盘碎片/TRIM ====================
    Write-Row '@@T 存储优化状态'
    try {
        $opt = Get-Volume -ErrorAction SilentlyContinue | Where-Object { $_.DriveLetter }
        if ($opt) {
            Write-Row '@@TBL 卷 | 文件系统 | 健康 | 碎片整理状态'
            foreach ($v in $opt) {
                $health = [string]$v.HealthStatus
                Write-Row "| $($v.DriveLetter): | $($v.FileSystemType) | $health | — |"
            }
            Write-Row ''
        }
        $lastOpt = & defrag C: /A 2>&1 | Out-String
        if ($lastOpt -match '(碎片|Fragmentation|需要|Needed)') {
            foreach ($l in ($lastOpt -split "`r?`n")) {
                if ($l.Trim() -and $l -match '(碎片|Fragmentation|需要|Needed|上次|Last)') { Write-Row "  $($l.Trim())" }
            }
        }
    } catch { }
    Write-Row ''

    # ==================== 内存诊断结果 ====================
    Write-Row '@@T 内存诊断结果'
    try {
        $md = Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-MemoryDiagnostics-Results' } -MaxEvents 3 -ErrorAction Stop
        if ($md) {
            Write-Row '@@TBL 时间 | 结果'
            foreach ($e in $md) {
                $msg = ($e.Message -replace '\s+', ' ')
                if ($msg.Length -gt 100) { $msg = $msg.Substring(0, 100) }
                Write-Row "| $($e.TimeCreated.ToString('yyyy-MM-dd HH:mm')) | $msg |"
            }
            Write-Row ''
        } else {
            Write-Row '  （从未运行过内存诊断）'
        }
    } catch {
        Write-Row '  （无内存诊断记录）'
    }
    Write-Row ''

    # ==================== 环境健康度汇总 ====================
    Write-Row '@@T 系统环境健康度汇总'
    $checks = @()
    try {
        $os = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
        if ($os) {
            $upDays = ((Get-Date) - [datetime]$os.LastBootUpTime).TotalDays
            $checks += [pscustomobject]@{ Name = '运行时长'; Value = "$([math]::Round($upDays,1)) 天"; Verdict = $(if ($upDays -gt 30) { '建议重启' } else { '正常' }) }
        }
    } catch { }
    try {
        $pf = Get-CimInstance Win32_PageFileUsage -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($pf) {
            $pct = if ($pf.AllocatedBaseSize -gt 0) { [math]::Round($pf.CurrentUsage / $pf.AllocatedBaseSize * 100, 0) } else { 0 }
            $checks += [pscustomobject]@{ Name = '页文件使用'; Value = "$pct %"; Verdict = $(if ($pct -gt 80) { '偏高' } else { '正常' }) }
        }
    } catch { }
    try {
        $dc = Get-ChildItem "$env:SystemRoot\System32\config" -Filter '*.LOG*' -ErrorAction SilentlyContinue
        $checks += [pscustomobject]@{ Name = '注册表日志文件'; Value = "$(@($dc).Count) 个"; Verdict = '正常' }
    } catch { }
    try {
        $winsxs = Get-ChildItem "$env:SystemRoot\WinSxS" -Directory -ErrorAction SilentlyContinue
        $checks += [pscustomobject]@{ Name = 'WinSxS 组件'; Value = "$(@($winsxs).Count) 个目录"; Verdict = '正常' }
    } catch { }
    if ($checks.Count -gt 0) {
        Write-Row '@@TBL 检查项 | 数值 | 判定'
        foreach ($c in $checks) { Write-Row "| $($c.Name) | $($c.Value) | $($c.Verdict) |" }
        Write-Row ''
    }
}
