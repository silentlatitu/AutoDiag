# ============================================================
#  AutoDiag Dashboard · HTTP 服务 + 采集循环
#  纯 PowerShell 实现, 无第三方依赖
#    GET  /                 -> 重定向到 /index.html
#    GET  /api/snapshot     -> 当前快照 JSON
#    GET  /api/report       -> 最近一次体检报告摘要 JSON
#    GET  /api/ping         -> 健康检查
#    GET  静态文件          -> web 目录
#  监听地址默认 http://127.0.0.1:8787/
# ============================================================

param(
    [int]$Port = 8787,
    [string]$Bind = '127.0.0.1',
    [int]$IntervalMs = 2000,
    [switch]$NoBrowser,
    [switch]$NoTask,
    [switch]$Quiet
)

$ErrorActionPreference = 'Continue'
$Here = Split-Path -Parent $MyInvocation.MyCommand.Path
$Root = Split-Path -Parent $Here

. (Join-Path $Root 'lib\common.ps1')
. (Join-Path $Root 'lib\dashboard_collect.ps1')
. (Join-Path $Root 'lib\dashboard_extra.ps1')
. (Join-Path $Root 'lib\dashboard_deep.ps1')

$WebDir = Join-Path $Root 'web'
$SnapPath = Join-Path $AD.State 'dashboard_snapshot.json'
$LogPath = Join-Path $AD.Logs 'dashboard.log'

# ---------- 日志 ----------
function Write-DSLog {
    param([string]$Text)
    $line = "[{0}] {1}" -f (Get-Date -Format 'HH:mm:ss'), $Text
    try {
        $dir = Split-Path -Parent $LogPath
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        Add-Content -LiteralPath $LogPath -Value $line -Encoding UTF8
    } catch { }
    if (-not $Quiet) { Write-Host $line -ForegroundColor DarkGray }
}

# ---------- 报告摘要 ----------
# ---------- 报告列表 ----------
function Get-DSReportList {
    $desk = Get-ADDesktopPath
    $folder = Join-Path $desk 'AutoDiag'
    $list = @()
    if (-not (Test-Path -LiteralPath $folder)) { return @{ folder = $folder; reports = @() } }
    $dirs = Get-ChildItem -LiteralPath $folder -Directory -ErrorAction SilentlyContinue | Sort-Object Name -Descending
    foreach ($d in $dirs) {
        $txt = Get-ChildItem -LiteralPath $d.FullName -Filter '*.txt' -ErrorAction SilentlyContinue | Select-Object -First 1
        $jsn = Get-ChildItem -LiteralPath $d.FullName -Filter '*.json' -ErrorAction SilentlyContinue | Select-Object -First 1
        $htm = Get-ChildItem -LiteralPath $d.FullName -Filter '*.html' -ErrorAction SilentlyContinue | Select-Object -First 1
        # 跳过空目录(体检中途退出/未跑完留下的)
        if (-not $txt -and -not $htm) { continue }
        $warn = 0; $dur = 0; $mode = ''
        if ($jsn) {
            try {
                $j = [System.IO.File]::ReadAllText($jsn.FullName, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
                if ($j.warnings) { $warn = @($j.warnings).Count }
                if ($j.durationSec) { $dur = $j.durationSec }
                if ($j.mode) { $mode = $j.mode }
            } catch { }
        }
        $list += [ordered]@{
            stamp = $d.Name
            mode = $mode
            warnings = $warn
            durationSec = $dur
            sizeKB = $(if ($txt) { [math]::Round($txt.Length / 1KB, 1) } else { 0 })
            hasTxt = [bool]$txt
            hasJson = [bool]$jsn
            hasHtml = [bool]$htm
            preferred = $(if ($txt) { 'txt' } elseif ($htm) { 'html' } else { 'json' })
            time = $(try { $d.CreationTime.ToString('yyyy-MM-dd HH:mm:ss') } catch { '' })
        }
    }
    return @{ folder = $folder; reports = $list }
}

# ---------- 读取报告内容 ----------
function Get-DSReportContent {
    param([string]$Stamp, [string]$Kind)
    $desk = Get-ADDesktopPath
    $dir = Join-Path (Join-Path $desk 'AutoDiag') $Stamp
    $o = [ordered]@{ ok = $false; stamp = $Stamp; kind = $Kind; actualKind = $Kind; text = ''; error = ''; files = @() }
    if (-not (Test-Path -LiteralPath $dir)) { $o.error = '报告目录不存在'; return $o }

    # 列出目录里实际有什么
    $avail = @{}
    foreach ($ext in 'txt','html','json') {
        $f = Get-ChildItem -LiteralPath $dir -Filter "*.$ext" -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($f) { $avail[$ext] = $f }
    }
    $o.files = @($avail.Keys | Sort-Object)

    # 找请求的格式, 找不到就按 txt -> html -> json 回退
    $order = @($Kind) + @('txt','html','json') | Select-Object -Unique
    $file = $null
    $actual = $Kind
    foreach ($k in $order) {
        if ($avail.ContainsKey($k)) { $file = $avail[$k]; $actual = $k; break }
    }
    if (-not $file) {
        $o.error = "该报告目录里没有任何文件（可能体检中途退出）。已尝试: $(($order) -join ', ')"
        return $o
    }
    $o.actualKind = $actual
    try {
        $o.text = [System.IO.File]::ReadAllText($file.FullName, [System.Text.Encoding]::UTF8)
        $o.ok = $true
    } catch {
        $o.error = $_.Exception.Message
    }
    return $o
}

function Get-DSLatestReport {
    $desk = Get-ADDesktopPath
    $folder = Join-Path $desk 'AutoDiag'
    $o = [pscustomobject]@{
        Found = $false; Stamp = ''; Dir = ''
        Warnings = @(); Scores = @(); TotalSec = 0; Files = @()
    }
    if (-not (Test-Path -LiteralPath $folder)) { return $o }
    $dirs = Get-ChildItem -LiteralPath $folder -Directory -ErrorAction SilentlyContinue | Sort-Object Name -Descending
    if (-not $dirs) { return $o }
    $latest = $dirs | Select-Object -First 1
    $o.Found = $true
    $o.Stamp = $latest.Name
    $o.Dir = $latest.FullName
    $o.Files = @(Get-ChildItem -LiteralPath $latest.FullName -File -ErrorAction SilentlyContinue | ForEach-Object { $_.Name })
    $json = Get-ChildItem -LiteralPath $latest.FullName -Filter '*.json' -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($json) {
        try {
            $raw = [System.IO.File]::ReadAllText($json.FullName, [System.Text.Encoding]::UTF8)
            $j = $raw | ConvertFrom-Json
            if ($j.warnings) { $o.Warnings = @($j.warnings) }
            if ($j.durationSec) { $o.TotalSec = $j.durationSec }
            $sc = @()
            if ($j.facts -and $j.facts.Scores) {
                foreach ($p in $j.facts.Scores.PSObject.Properties) {
                    $sc += [pscustomobject]@{ Name = $p.Name; Value = $p.Value }
                }
            }
            $o.Scores = $sc
        } catch { }
    }
    return $o
}

# ---------- 前端按钮触发的小动作 ----------
function Handle-DSAction {
    param([string]$Action)
    switch ($Action) {
        'openreport' {
            $r = Get-DSLatestReport
            if ($r.Found) {
                $html = Get-ChildItem -LiteralPath $r.Dir -Filter '*.html' -ErrorAction SilentlyContinue | Select-Object -First 1
                if ($html) { Start-Process $html.FullName; return "已打开 $($html.Name)" }
                Start-Process $r.Dir; return '已打开报告目录'
            }
            return '还没有体检报告'
        }
        'opendesktop' {
            $folder = Join-Path (Get-ADDesktopPath) 'AutoDiag'
            if (Test-Path -LiteralPath $folder) { Start-Process $folder; return '已打开报告文件夹' }
            return '报告文件夹还不存在'
        }
        'runfull' {
            $main = Join-Path $Root 'AutoDiag.ps1'
            Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe') `
                -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-File', $main, '-Mode','full','-NoTask') `
                -WindowStyle Minimized
            return '已启动全量体检（窗口最小化，约 2-4 分钟）'
        }
        'runlight' {
            $main = Join-Path $Root 'AutoDiag.ps1'
            Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe') `
                -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-File', $main, '-Mode','light','-NoTask') `
                -WindowStyle Minimized
            return '已启动轻量体检（约 40-90 秒）'
        }
        'clearhistory' {
            $global:DSCache = $null
            Initialize-DSCollector
            return '历史曲线已清空'
        }
        default {
            return "未知动作: $Action"
        }
    }
}

# ---------- 启动 ----------
if (-not (Test-Path -LiteralPath $WebDir)) {
    Write-Host "找不到 web 目录: $WebDir" -ForegroundColor Red
    exit 1
}

Initialize-DSCollector
Write-DSLog "采集器已初始化"

# 注意: 预热很慢(10-16 秒), 必须先监听端口再预热,
# 否则浏览器打开时连不上, 表现为"界面出不来"

$listener = New-Object System.Net.HttpListener
$prefix = "http://${Bind}:$Port/"
$listener.Prefixes.Add($prefix)
try {
    $listener.Start()
} catch {
    # 端口冲突: 先看看是不是已经有一个 AutoDiag 服务在跑
    $isOurs = $false
    $existingMs = 0
    try {
        $probe = Invoke-WebRequest -Uri "http://127.0.0.1:$Port/api/ping" -UseBasicParsing -TimeoutSec 3 -ErrorAction Stop
        if ($probe.StatusCode -eq 200 -and $probe.Content -match '"ok"') {
            $isOurs = $true
            $pj = $probe.Content | ConvertFrom-Json
            if ($pj.collectMs) { $existingMs = $pj.collectMs }
        }
    } catch { }

    if ($isOurs) {
        Write-Host ''
        Write-Host "  AutoDiag 服务已经在运行了（端口 $Port）" -ForegroundColor Green
        Write-Host "  直接打开: http://127.0.0.1:$Port/cc.html" -ForegroundColor Cyan
        Write-Host ''
        Write-Host '  如果要重启, 请先关闭旧的服务窗口, 或在任务管理器结束对应 powershell 进程。' -ForegroundColor Gray
        Write-Host ''
        if (-not $NoBrowser) {
            try { Start-Process "http://127.0.0.1:$Port/cc.html" | Out-Null } catch { }
        }
        # 给启动器一个明确的返回码: 2 = 已在运行
        exit 2
    }

    # 不是我们的服务, 真的被别的程序占了
    $owner = ''
    try {
        $conn = Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction Stop | Select-Object -First 1
        if ($conn) {
            $op = Get-Process -Id $conn.OwningProcess -ErrorAction SilentlyContinue
            if ($op) { $owner = "$($op.ProcessName) (PID $($op.Id))" }
        }
    } catch { }

    Write-Host ''
    Write-Host "  端口 $Port 被占用，无法启动" -ForegroundColor Red
    if ($owner) { Write-Host "  占用者: $owner" -ForegroundColor Yellow }
    Write-Host "  换个端口试试:  powershell -File src\dashboard_server.ps1 -Port 8788" -ForegroundColor Yellow
    Write-Host ''
    exit 1
}
# ---------- 端口已通, 预热放后台(前台立刻可访问) ----------
$global:DSReady = $false
$global:DSCache = $null
try {
    if (Get-Command Initialize-DSXFast -ErrorAction SilentlyContinue) { Initialize-DSXFast }
    if (Get-Command Start-DPBackgroundWarmup -ErrorAction SilentlyContinue) { Start-DPBackgroundWarmup }
} catch { }

# 用后台线程跑首轮采集, 主线程立刻进入请求循环
$script:WarmJob = $null
try {
    $wrs = [runspacefactory]::CreateRunspace()
    $wrs.ApartmentState = 'MTA'
    $wrs.ThreadOptions = 'ReuseThread'
    $wrs.Open()
    $wps = [powershell]::Create()
    $wps.Runspace = $wrs
    [void]$wps.AddScript({
        param($libDir, $snapPath)
        . (Join-Path $libDir 'common.ps1')
        . (Join-Path $libDir 'dashboard_collect.ps1')
        . (Join-Path $libDir 'dashboard_extra.ps1')
        . (Join-Path $libDir 'dashboard_deep.ps1')
        Initialize-DSCollector
        Initialize-DSXFast
        $runs = Get-DSSnapshot
        $json = $runs | ConvertTo-Json -Depth 8 -Compress
        try {
            if ($snapPath) { [System.IO.File]::WriteAllText($snapPath, $json, (New-Object System.Text.UTF8Encoding($false))) }
        } catch { }
        return $json
    })
    [void]$wps.AddArgument((Join-Path $Root 'lib'))
    [void]$wps.AddArgument($SnapPath)
    $wh = $wps.BeginInvoke()
    $script:WarmJob = [pscustomobject]@{ PS = $wps; Handle = $wh; Runspace = $wrs; Done = $false }
    Write-DSLog '首轮采集已在后台启动'
} catch {
    Write-DSLog ("后台预热启动失败: " + $_.Exception.Message)
}


Write-Host ''
Write-Host '  ╔════════════════════════════════════════════════════════╗' -ForegroundColor Cyan
Write-Host '  ║   AutoDiag 管理大屏已启动                              ║' -ForegroundColor Cyan
Write-Host '  ╚════════════════════════════════════════════════════════╝' -ForegroundColor Cyan
Write-Host ''
Write-Host "   地址    : $prefix" -ForegroundColor Green
Write-Host "   刷新    : 每 ${IntervalMs} ms 采一次" -ForegroundColor Gray
Write-Host "   退出    : 关掉这个窗口，或按 Ctrl+C" -ForegroundColor Gray
Write-Host ''

# 注册开机自启(可选)
if (-not $NoTask) {
    try {
        . (Join-Path $Root 'lib\task.ps1')
        $dashTask = 'AutoDiag-Dashboard'
        $exist = Get-ScheduledTask -TaskName $dashTask -ErrorAction SilentlyContinue
        if (-not $exist) {
            $vbs = Join-Path $Root 'AutoDiag-Dashboard.vbs'
            if (Test-Path -LiteralPath $vbs) {
                Write-DSLog "提示: 如需开机自启大屏, 右键 AutoDiag-Task.bat 选择安装"
            }
        }
    } catch { }
}

# 打开浏览器
if (-not $NoBrowser) {
    try { Start-Process $prefix | Out-Null } catch { }
}

# ---------- 快照缓存 ----------
$global:DSCache = $null
$global:DSCacheTime = [datetime]::MinValue

function Update-DSCache {
    try {
        $snap = Get-DSSnapshot
        $global:DSCache = $snap
        $global:DSCacheTime = Get-Date
        $null = Save-DSSnapshot -Snap $snap -Path $SnapPath
    } catch {
        Write-DSLog "采集失败: $($_.Exception.Message)"
    }
}

# 后台采集线程(定时器)
$timer = New-Object System.Timers.Timer
$timer.Interval = $IntervalMs
$timer.AutoReset = $true
$timerAction = {
    try {
        $snap = Get-DSSnapshot
        $global:DSCache = $snap
        $global:DSCacheTime = Get-Date
        $null = Save-DSSnapshot -Snap $snap -Path $SnapPath
    } catch { }
}
# 定时器在独立线程池执行, 无法直接调 PowerShell 函数,
# 所以这里采用主循环采集 + 异步响应(见下)
$timer.Enabled = $false

# ---------- 静态文件 ----------
$mimeMap = @{
    '.html' = 'text/html; charset=utf-8'
    '.htm'  = 'text/html; charset=utf-8'
    '.css'  = 'text/css; charset=utf-8'
    '.js'   = 'application/javascript; charset=utf-8'
    '.json' = 'application/json; charset=utf-8'
    '.svg'  = 'image/svg+xml'
    '.png'  = 'image/png'
    '.jpg'  = 'image/jpeg'
    '.ico'  = 'image/x-icon'
    '.woff2'= 'font/woff2'
}

function Send-DSResponse {
    param($Response, [int]$Status, [string]$ContentType, [byte[]]$Body)
    try {
        $Response.StatusCode = $Status
        $Response.ContentType = $ContentType
        $Response.Headers['Cache-Control'] = 'no-store'
        $Response.Headers['Access-Control-Allow-Origin'] = '*'
        if ($null -eq $Body) { $Body = New-Object byte[] 0 }
        $Response.ContentLength64 = $Body.Length
        if ($Body.Length -gt 0) {
            $Response.OutputStream.Write($Body, 0, $Body.Length)
        }
        $Response.OutputStream.Flush()
    } catch { }
    finally {
        try { $Response.Close() } catch { }
    }
}

function Send-DSJson {
    param($Response, $Object, [int]$Status = 200)
    $json = $Object | ConvertTo-Json -Depth 10 -Compress
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($json)
    Send-DSResponse -Response $Response -Status $Status -ContentType 'application/json; charset=utf-8' -Body $bytes
}

function Send-DSFile {
    param($Response, [string]$Path)
    try {
        $full = [System.IO.Path]::GetFullPath($Path)
        # 防目录穿越
        $webFull = [System.IO.Path]::GetFullPath($WebDir)
        if (-not $full.StartsWith($webFull, [StringComparison]::OrdinalIgnoreCase)) {
            Send-DSResponse -Response $Response -Status 403 -ContentType 'text/plain; charset=utf-8' -Body ([System.Text.Encoding]::UTF8.GetBytes('403'))
            return
        }
        if (-not (Test-Path -LiteralPath $full)) {
            Send-DSResponse -Response $Response -Status 404 -ContentType 'text/plain; charset=utf-8' -Body ([System.Text.Encoding]::UTF8.GetBytes('404 Not Found'))
            return
        }
        $ext = [System.IO.Path]::GetExtension($full).ToLower()
        $ct = 'application/octet-stream'
        if ($mimeMap.ContainsKey($ext)) { $ct = $mimeMap[$ext] }
        $bytes = [System.IO.File]::ReadAllBytes($full)
        Send-DSResponse -Response $Response -Status 200 -ContentType $ct -Body $bytes
    } catch {
        Send-DSResponse -Response $Response -Status 500 -ContentType 'text/plain; charset=utf-8' -Body ([System.Text.Encoding]::UTF8.GetBytes('500'))
    }
}

# ---------- 主循环 ----------
$lastCollect = [datetime]::MinValue
$running = $true
$pending = $null
Write-DSLog "开始服务, 监听 $prefix"

function Start-NextContext {
    # 异步挂起一个等待; 用 BeginGetContext 避免同步 Wait 卡住采集节奏
    try {
        $script:CtxState = $null
        $script:CtxAsync = $listener.BeginGetContext(
            { param($ar) $script:CtxState = $ar },
            $null
        )
        return $true
    } catch {
        return $false
    }
}

$script:CtxAsync = $null
$script:CtxState = $null

function Start-NextContext {
    # 用 BeginGetContext 异步等待, 避免同步 Wait 卡住采集节奏
    if ($script:CtxAsync) { return $true }
    try {
        $script:CtxAsync = $listener.BeginGetContext($null, $null)
        return $true
    } catch {
        $script:CtxAsync = $null
        return $false
    }
}

$null = Start-NextContext

try {
    while ($running -and $listener.IsListening) {
        # 接收后台首轮采集结果
        if ($script:WarmJob -and -not $script:WarmJob.Done) {
            $wj = $script:WarmJob
            if ($wj.Handle.IsCompleted) {
                try {
                    $res = $wj.PS.EndInvoke($wj.Handle)
                    if ($res -and $res.Count -gt 0 -and $res[0]) {
                        $obj = $res[0] | ConvertFrom-Json
                        $global:DSCache = $obj
                        $global:DSCacheTime = Get-Date
                        $global:DSReady = $true
                        Write-DSLog '首轮采集完成, 数据已就绪'
                    }
                } catch {
                    Write-DSLog ("读取首轮结果失败: " + $_.Exception.Message)
                }
                try { $wj.PS.Dispose() } catch { }
                try { $wj.Runspace.Dispose() } catch { }
                $wj.Done = $true
                $script:WarmJob = $null
                # 慢初始化(服务/驱动清单)与补采一起放到第二个后台任务, 主线程绝不阻塞
                try {
                    if (Get-Command Start-DSXSlowInBackground -ErrorAction SilentlyContinue) {
                        Start-DSXSlowInBackground
                    }
                    Write-DSLog '慢数据(服务/驱动)已在后台补采'
                } catch {
                    Write-DSLog ("慢数据补采启动失败: " + $_.Exception.Message)
                }
            }
        }

        # 采集(到点就采); 后台首轮还没完成时先不采, 避免两套状态打架
        if (((Get-Date) - $lastCollect).TotalMilliseconds -ge $IntervalMs) {
            if ($null -ne $global:DSCache) {
                Update-DSCache
            }
            $lastCollect = Get-Date
        }
        # 检查异步等待是否完成
        $ctx = $null
        $async = $script:CtxAsync
        if ($async) {
            try {
                if ($async.AsyncWaitHandle.WaitOne(150)) {
                    $script:CtxAsync = $null
                    try { $ctx = $listener.EndGetContext($async) } catch { $ctx = $null }
                }
            } catch {
                $script:CtxAsync = $null
            }
        } else {
            Start-Sleep -Milliseconds 50
        }

        if ($null -eq $ctx) {
            $null = Start-NextContext
            continue
        }

        # 立刻重新挂起等待, 保证下一轮采集不被阻塞
        $null = Start-NextContext

        $resp = $null
        $path = '/'
        try {
            $req = $ctx.Request
            $resp = $ctx.Response
            $path = $req.Url.AbsolutePath
        } catch {
            continue
        }

        try {
            if ($path -eq '/' -or $path -eq '') {
                $body = [System.Text.Encoding]::UTF8.GetBytes('<!doctype html><meta charset="utf-8"><meta http-equiv="refresh" content="0;url=/index.html"><a href="/index.html">index.html</a>')
                Send-DSResponse -Response $resp -Status 200 -ContentType 'text/html; charset=utf-8' -Body $body
            }
            elseif ($path -eq '/api/snapshot') {
                $snapOut = $global:DSCache
                if ($null -eq $snapOut) {
                    # 预热还没完成: 返回占位对象, 让前端显示"连接中"而不是卡死
                    $snapOut = [ordered]@{
                        ready = $false
                        ts = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
                        host = $env:COMPUTERNAME
                        os = ''
                        uptime = ''
                        bootTime = ''
                        collectMs = 0
                        cpu = [ordered]@{ usage = 0; clock = 0; clockPct = 0; base = 0; name = ''; threads = 0; cores = 0 }
                        mem = [ordered]@{ Pct = 0; UsedGb = 0; TotalGb = 0; FreeGb = 0; CommitGb = 0; CommitLimitGb = 0 }
                        disk = [ordered]@{ BusyPct = 0; ReadMBps = 0; WriteMBps = 0; Volumes = @() }
                        net = [ordered]@{ DownKBps = 0; UpKBps = 0; Interfaces = @() }
                        gpu = [ordered]@{ Available = $false; Name = '' }
                        temp = @()
                        history = [ordered]@{ time = @(); cpu = @(); mem = @(); disk = @(); netD = @(); netU = @(); gpuT = @() }
                    }
                } else {
                    # 快照可能来自后台线程的 JSON 反序列化结果(PSObject), 用 Add-Member 加字段
                    try {
                        $snapOut | Add-Member -NotePropertyName 'ready' -NotePropertyValue $true -Force
                    } catch {
                        try { $snapOut['ready'] = $true } catch { }
                    }
                }
                Send-DSJson -Response $resp -Object $snapOut
            }
            elseif ($path -eq '/api/report') {
                Send-DSJson -Response $resp -Object (Get-DSLatestReport)
            }
            elseif ($path -eq '/api/reports') {
                # 列出桌面 AutoDiag 下所有报告
                Send-DSJson -Response $resp -Object (Get-DSReportList)
            }
            elseif ($path -match '^/api/report/([0-9_]+)/(txt|html|json)$') {
                # 读取指定报告的某一份文件
                Send-DSJson -Response $resp -Object (Get-DSReportContent -Stamp $Matches[1] -Kind $Matches[2])
            }
            elseif ($path -eq '/api/ping') {
                Send-DSJson -Response $resp -Object ([ordered]@{
                    ok = $true
                    ts = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
                    collectMs = $(if ($global:DSCache) { $global:DSCache.collectMs } else { 0 })
                })
            }
            elseif ($path -match '^/api/action/([a-z]+)$') {
                $act = $Matches[1]
                $msg = Handle-DSAction -Action $act
                Send-DSJson -Response $resp -Object ([ordered]@{ ok = $true; action = $act; message = $msg })
            }
            else {
                $rel = $path.TrimStart('/')
                if ($rel -eq '') { $rel = 'cc.html' }
                $rel = $rel -replace '/', '\'
                Send-DSFile -Response $resp -Path (Join-Path $WebDir $rel)
            }
        } catch {
            Write-DSLog "处理请求 $path 出错: $($_.Exception.Message)"
            try {
                Send-DSResponse -Response $resp -Status 500 -ContentType 'text/plain; charset=utf-8' -Body ([System.Text.Encoding]::UTF8.GetBytes('500 ' + $_.Exception.Message))
            } catch { }
        }
    }
}
catch {
    Write-DSLog "主循环异常: $($_.Exception.Message) @ $($_.InvocationInfo.ScriptLineNumber)"
}
finally {
    try { $listener.Stop(); $listener.Close() } catch { }
    Write-DSLog '服务已停止'
    Write-Host '大屏服务已停止' -ForegroundColor Yellow
}
