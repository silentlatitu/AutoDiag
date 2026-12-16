# ============================================================
#  模块 00 —— 系统就绪 / 开机链路 / 启动项
#  关注: 是否等到了内核+火绒加载完成; 开机各阶段耗时; 启动项健康
# ============================================================

function Invoke-ADModule-SysReady {
    param($Cfg)

    # ---------- 运行上下文 ----------
    Write-Row '@@T 本次运行环境'
    Write-Row "运行模式 = $($global:ADRunKind)"
    Write-Row "启动时间 = $((Get-Date).ToString('yyyy-MM-dd HH:mm:ss'))"
    Write-Row "当前用户 = $env:USERDOMAIN\$env:USERNAME"
    Write-Row "管理员权限 = $(if (Test-ADAdmin) { '是' } else { '否(部分项将无数据)' })"
    Write-Row "PowerShell 版本 = $($PSVersionTable.PSVersion)"
    Write-Row "系统 = $([System.Environment]::OSVersion.VersionString)"
    Write-Row ''

    # ---------- 开机/登录偏移 ----------
    Write-Row '@@T 开机时间线'
    $bootDt = $null
    try {
        $bootDt = (Get-CimInstance Win32_OperatingSystem).LastBootUpTime
    } catch { }
    if (-not $bootDt) {
        try { $bootDt = (Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop).LastBootUpTime } catch { }
    }
    if ($bootDt) {
        $bootDt = [datetime]$bootDt
        $up = (Get-Date) - $bootDt
        Write-Row "本次开机 = $($bootDt.ToString('yyyy-MM-dd HH:mm:ss'))"
        Write-Row "已运行 = $([int]$up.TotalHours) 小时 $($up.Minutes) 分"
        Write-Row "距开机 = $([int]$up.TotalMinutes) 分钟 (本脚本被触发时)"
        $holdoff = 0
        if ($Cfg.Startup -and $Cfg.Startup.HoldoffMinutes) { $holdoff = [int]$Cfg.Startup.HoldoffMinutes }
        if ($up.TotalMinutes -lt $holdoff) {
            Write-Row "@@WARN 距开机不足 $holdoff 分钟, 部分重度检测结果仅供参考"
        }
    } else {
        Write-Row '（无法取得开机时间：CIM 查询受限，可尝试以管理员运行）'
    }
    Write-Row ''

    # ---------- 关键进程 ----------
    Write-Row '@@T 关键进程状态 (内核 → 安全软件 → 桌面)'
    $procs = @{}
    try {
        Get-Process -ErrorAction SilentlyContinue | ForEach-Object { $procs[$_.ProcessName.ToLower()] = $_ }
    } catch { }

    $rows = @()
    $missingCritical = 0
    $strictMissing = @()
    $rules = @()
    if ($Cfg.ProcessRules) { $rules = $Cfg.ProcessRules }
    foreach ($rule in $rules) {
        $n = [string]$rule.Name
        $p = $procs[$n.ToLower()]
        $state = if ($p) { '运行中' } else { '未运行' }
        $startTime = ''
        if ($p) {
            try { $startTime = $p.StartTime.ToString('HH:mm:ss') } catch { $startTime = '受限' }
        }
        $mem = if ($p) { Convert-ADBytes ($p.WorkingSet64) 1 } else { '-' }
        $stateKey = if ($p) { 'Running' } else { 'Stopped' }
        $score = if ($stateKey -eq ([string]$rule.Expect).Trim()) { '正常' } else { '异常' }
        if ($rule.Mode -eq 'Strict' -and $score -eq '异常') {
            $missingCritical++
            $strictMissing += "$n($($rule.Note)) 期望$($rule.Expect)"
        }
        $rows += "| $n | $($rule.Note) | $state | $startTime | $mem | $score |"
    }
    Write-Row '@@TBL 进程 | 说明 | 状态 | 启动时刻 | 内存 | 判定'
    foreach ($r in $rows) { Write-Row $r }
    Write-Row ''
    if ($missingCritical -gt 0) {
        Write-Row "@@WARN 有 $missingCritical 个关键进程未达期望状态: $($strictMissing -join ' ; ')"
    } else {
        Write-Row '@@OK 关键进程全部符合预期'
    }
    Write-Row ''

    # ---------- 关键进程启动耗时 (从系统启动算) ----------
    Write-Row '@@T 关键组件就绪耗时 (相对开机)'
    $bootRef = $null
    try { $bootRef = (Get-CimInstance Win32_OperatingSystem).LastBootUpTime } catch { }
    if ($bootRef) {
        $b = [datetime]$bootRef
        $targets = @('System','smss','csrss','wininit','services','lsass','HipsDaemon','explorer','dwm')
        Write-Row '@@TBL 组件 | 启动(相对开机) | 内存 | 备注'
        foreach ($t in $targets) {
            $p = $procs[$t.ToLower()]
            if ($p) {
                $off = '受限'
                try {
                    $sec = ($p.StartTime - $b).TotalSeconds
                    if ($sec -ge 0 -and $sec -lt 86400) { $off = '+' + [math]::Round($sec, 2) + ' s' }
                    else { $off = '受限(非本机时间/权限)' }
                } catch { $off = '受限(需管理员)' }
                Write-Row "| $t | $off | $(Convert-ADBytes $p.WorkingSet64 1) | |"
            } else {
                Write-Row "| $t | - | - | 未运行 |"
            }
        }
        Write-Row ''
        Write-Row '@@NOTE 非管理员运行时, 系统级进程的启动时间读不到(显示"受限")，不影响其它结论。'
        Write-Row ''
    }

    # ---------- 火绒专用 ----------
    Write-Row '@@T 安全软件(火绒)加载情况'
    $hr = @()
    foreach ($k in $procs.Keys) {
        if ($k -match '^(hips|hr|huorong)') { $hr += $procs[$k] }
    }
    if ($hr.Count -gt 0) {
        Write-Row '@@TBL 进程 | PID | 启动时刻 | 内存 | 路径'
        foreach ($p in ($hr | Sort-Object ProcessName)) {
            $st = '受限'; try { $st = $p.StartTime.ToString('HH:mm:ss') } catch { }
            $path = '-'; try { if ($p.Path) { $path = $p.Path } } catch { }
            Write-Row "| $($p.ProcessName) | $($p.Id) | $st | $(Convert-ADBytes $p.WorkingSet64 1) | $path |"
        }
        Write-Row ''
        Write-Row "@@OK 火绒相关进程 $($hr.Count) 个在线"
        # 主控进程还是守护进程
        $daemon = $hr | Where-Object { $_.ProcessName -match 'Daemon|svc' }
        if ($daemon) {
            Write-Row "@@OK 火绒守护进程在运行 —— 实时防护可用"
        } else {
            Write-Row '@@WARN 只看到火绒界面进程，没看到守护进程(HipsDaemon)，实时防护可能未开启'
        }
    } else {
        Write-Row '@@WARN 未发现火绒进程 (Hips*), 若已卸载可忽略'
    }
    Write-Row ''

    # 火绒驱动
    try {
        $drv = Get-CimInstance Win32_SystemDriver -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^(hips|hr|sysdiag)' }
        if ($drv) {
            Write-Row '@@TBL 火绒驱动 | 状态 | 启动方式'
            foreach ($d in $drv) { Write-Row "| $($d.Name) | $($d.State) | $($d.StartMode) |" }
            Write-Row ''
        }
    } catch { }

    # ---------- 引导耗时 ----------
    Write-Row '@@T 启动与登录耗时 (事件日志估算)'
    try {
        $since = (Get-Date).AddDays(-7)
        $ev = Get-WinEvent -FilterHashtable @{
            LogName = 'Microsoft-Windows-Diagnostics-Performance/Operational'
            Id      = 100,101,102,103,109,110
            StartTime = $since
        } -MaxEvents 40 -ErrorAction SilentlyContinue
        if ($ev) {
            Write-Row '@@TBL 时间 | 事件 | 含义 | 关键数据'
            foreach ($e in ($ev | Sort-Object TimeCreated -Descending | Select-Object -First 15)) {
                $meaning = switch ($e.Id) {
                    100 { '系统启动完成' }
                    101 { '应用启动慢' }
                    102 { '驱动加载慢' }
                    103 { '服务启动慢' }
                    109 { '启动性能降级' }
                    110 { '启动性能降级(前一次)' }
                    default { $e.Id }
                }
                $data = ''
                try {
                    $xml = [xml]$e.ToXml()
                    $vals = @()
                    foreach ($d in $xml.Event.EventData.Data) {
                        if ($d.Name -match 'BootTime|MainPath|TotalTime|Degradation|Name') { $vals += "$($d.Name)=$($d.'#text')" }
                    }
                    $data = ($vals -join '; ')
                } catch { }
                Write-Row "| $($e.TimeCreated.ToString('MM-dd HH:mm:ss')) | $($e.Id) | $meaning | $data |"
            }
            Write-Row ''
        } else {
            Write-Row '（无法读取启动性能日志, 可能已被关闭或时间范围无记录）'
            Write-Row ''
        }
    } catch {
        Write-Row "（启动性能日志读取失败: $($_.Exception.Message)）"
        Write-Row ''
    }

    # ---------- 快速启动 / 引导配置 ----------
    Write-Row '@@T 引导与快速启动配置'
    try {
        $bcd = & bcdedit /enum '{current}' 2>&1 | Out-String
        $getv = {
            param($key)
            $m = [regex]::Match($bcd, "(?im)^\s*$key\s+(.+)$")
            if ($m.Success) { return $m.Groups[1].Value.Trim() } else { return '-' }
        }
        Write-Row "标识符 = $(& $getv 'identifier')"
        Write-Row "Windows 启动加载器 = $(& $getv 'description')"
        Write-Row "引导菜单等待 = $(& $getv 'timeout')"
        Write-Row "快速启动(hiberboot) = $(if ($bcd -match '(?i)hiberbootenabled\s+Yes') { '已开启' } else { '未开启/未知' })"
        $hb = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' -Name HiberbootEnabled -ErrorAction SilentlyContinue).HiberbootEnabled
        Write-Row "注册表 HiberbootEnabled = $hb"
        $fastMem = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management' -Name EnablePrefetcher -ErrorAction SilentlyContinue).EnablePrefetcher
        Write-Row "EnablePrefetcher = $fastMem (0=关 1=应用 2=引导 3=全开)"
        Write-Row ''
    } catch {
        Write-Row "（bcdedit 读取失败: $($_.Exception.Message)）"
        Write-Row ''
    }

    # ---------- 启动项 ----------
    Write-Row '@@T 自启动项 (Run / Startup 文件夹 / 计划任务)'
    $startupRows = @()
    $runKeys = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run',
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\RunOnce',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run',
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run',
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\RunOnce'
    )
    foreach ($k in $runKeys) {
        try {
            $props = Get-ItemProperty -Path $k -ErrorAction SilentlyContinue
            if ($props) {
                foreach ($pn in $props.PSObject.Properties) {
                    if ($pn.Name -like 'PS*') { continue }
                    $startupRows += "| 注册表 | $(Split-Path $k -Leaf) | $($pn.Name) | $(Resolve-ADPath $pn.Value) |"
                }
            }
        } catch { }
    }
    $folders = @(
        (Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Startup'),
        (Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs\Startup')
    )
    foreach ($f in $folders) {
        try {
            Get-ChildItem -LiteralPath $f -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'desktop.ini' } | ForEach-Object {
                $startupRows += "| 启动文件夹 | $(Split-Path $f -Leaf) | $($_.Name) | $($_.FullName) |"
            }
        } catch { }
    }
    try {
        Get-ScheduledTask -ErrorAction SilentlyContinue | Where-Object {
            $_.State -ne 'Disabled' -and $_.Triggers | Where-Object { $_.CimClass.CimClassName -match 'Logon|Boot' }
        } | ForEach-Object {
            $trg = ($_.Triggers | ForEach-Object { $_.CimClass.CimClassName }) -join ','
            $startupRows += "| 计划任务 | $trg | $($_.TaskName) | $(try { $_.Actions.Execute } catch { '-' }) |"
        }
    } catch { }

    if ($startupRows.Count -gt 0) {
        Write-Row '@@TBL 类型 | 位置 | 名称 | 命令/路径'
        foreach ($r in $startupRows) { Write-Row $r }
        Write-Row ''
        Write-Row "@@NOTE 共 $($startupRows.Count) 项自启动 (含 AutoDiag 自身)"
        Write-Row ''
    }

    # ---------- 启动项可疑判据 ----------
    $suspicious = @()
    foreach ($r in $startupRows) {
        if ($r -match '(?i)(temp\\|\\temp\\|%temp%|powershell.*(-enc|bypass)|mshta|wscript.*\.vbs|rundll32.*temp)') {
            $suspicious += $r
        }
    }
    if ($suspicious.Count -gt 0) {
        Write-Row "@@WARN 发现 $($suspicious.Count) 条可疑自启动项, 详见下表"
        Write-Row '@@TBL 可疑项'
        foreach ($s in $suspicious) { Write-Row $s }
        Write-Row ''
    }

    # ---------- 本次任务自身状态 ----------
    Write-Row '@@T AutoDiag 自身注册状态'
    try {
        $tasks = Get-ScheduledTask -TaskName 'AutoDiag-*' -ErrorAction SilentlyContinue
        if ($tasks) {
            Write-Row '@@TBL 任务名 | 状态 | 上次运行 | 上次结果 | 下次运行'
            foreach ($t in $tasks) {
                $i = $null
                try { $i = Get-ScheduledTaskInfo -TaskName $t.TaskName -ErrorAction SilentlyContinue } catch { }
                $lr = if ($i -and $i.LastRunTime) { $i.LastRunTime.ToString('MM-dd HH:mm:ss') } else { '-' }
                $result = if ($i) { $i.LastTaskResult } else { '-' }
                $nr = if ($i -and $i.NextRunTime) { $i.NextRunTime.ToString('MM-dd HH:mm:ss') } else { '-' }
                Write-Row "| $($t.TaskName) | $($t.State) | $lr | $result | $nr |"
            }
        } else {
            Write-Row '（尚未注册计划任务）'
        }
    } catch {
        Write-Row "（读取计划任务失败: $($_.Exception.Message)）"
    }
    Write-Row ''
}
