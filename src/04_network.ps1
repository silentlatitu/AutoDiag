# ============================================================
#  模块 04 —— 网络环境检测
#  连通性 / 丢包重传 / 海内外节点 / 常用网站 / 端口服务 / hosts / DNS / 路由 / 代理
# ============================================================

function Test-ADPing {
    param([string]$Target, [int]$Count = 10, [int]$TimeoutMs = 1500)
    $o = [pscustomobject]@{
        Target = $Target; Sent = 0; Recv = 0; LossPct = 100
        MinMs = $null; MaxMs = $null; AvgMs = $null; JitterMs = $null
        Ok = $false; Error = $null; Addr = ''
    }
    try {
        $ping = New-Object System.Net.NetworkInformation.Ping
        $times = @()
        for ($i = 0; $i -lt $Count; $i++) {
            try {
                $rep = $ping.Send($Target, $TimeoutMs)
                $o.Sent++
                if ($rep -and $rep.Status -eq [System.Net.NetworkInformation.IPStatus]::Success) {
                    $o.Recv++
                    $times += $rep.RoundtripTime
                    if ($rep.Address) { $o.Addr = $rep.Address.ToString() }
                }
            } catch {
                $o.Sent++
            }
        }
        $ping.Dispose()
        if ($o.Sent -gt 0) { $o.LossPct = [math]::Round((1 - $o.Recv / $o.Sent) * 100, 1) }
        if ($times.Count -gt 0) {
            $o.MinMs = ($times | Measure-Object -Minimum).Minimum
            $o.MaxMs = ($times | Measure-Object -Maximum).Maximum
            $o.AvgMs = [math]::Round(($times | Measure-Object -Average).Average, 1)
            if ($times.Count -gt 1) {
                $sum = 0
                for ($i = 1; $i -lt $times.Count; $i++) { $sum += [math]::Abs($times[$i] - $times[$i - 1]) }
                $o.JitterMs = [math]::Round($sum / ($times.Count - 1), 1)
            }
            $o.Ok = $true
        }
    } catch {
        $o.Error = $_.Exception.Message
    }
    return $o
}

function Test-ADTcpPort {
    param([string]$HostName, [int]$Port, [int]$TimeoutMs = 2000)
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    try {
        $c = New-Object System.Net.Sockets.TcpClient
        $iar = $c.BeginConnect($HostName, $Port, $null, $null)
        $ok = $iar.AsyncWaitHandle.WaitOne($TimeoutMs, $false)
        if ($ok) {
            $c.EndConnect($iar)
            $c.Close()
            $sw.Stop()
            return [pscustomobject]@{ Ok = $true; Ms = [int]$sw.ElapsedMilliseconds; Error = $null }
        } else {
            $c.Close()
            $sw.Stop()
            return [pscustomobject]@{ Ok = $false; Ms = [int]$sw.ElapsedMilliseconds; Error = '超时' }
        }
    } catch {
        $sw.Stop()
        return [pscustomobject]@{ Ok = $false; Ms = [int]$sw.ElapsedMilliseconds; Error = $_.Exception.Message }
    }
}

function Test-ADHttpStatus {
    param([string]$Url, [int]$TimeoutSec = 12)
    $o = [pscustomobject]@{ Url = $Url; Status = 0; Ok = $false; Ms = 0; Error = $null; Server = '' }
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    try {
        [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.SecurityProtocolType]::Tls12
        $req = [System.Net.HttpWebRequest]::Create($Url)
        $req.Method = 'GET'
        $req.Timeout = $TimeoutSec * 1000
        $req.ReadWriteTimeout = $TimeoutSec * 1000
        $req.UserAgent = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AutoDiag/1.0'
        $req.AllowAutoRedirect = $true
        $req.Proxy = [System.Net.WebRequest]::GetSystemWebProxy()
        $resp = $req.GetResponse()
        $o.Status = [int]$resp.StatusCode
        $o.Server = [string]$resp.Headers['Server']
        $o.Ok = ($o.Status -ge 200 -and $o.Status -lt 400)
        $resp.Close()
    } catch [System.Net.WebException] {
        if ($_.Exception.Response) {
            $o.Status = [int]$_.Exception.Response.StatusCode
            $o.Ok = ($o.Status -ge 200 -and $o.Status -lt 400)
        }
        $o.Error = $_.Exception.Message
    } catch {
        $o.Error = $_.Exception.Message
    }
    $sw.Stop()
    $o.Ms = [int]$sw.ElapsedMilliseconds
    return $o
}

function Invoke-ADModule-Network {
    param($Cfg)
    $n = $Cfg.Network
    if (-not $n) { $n = @{} }
    $cnt = if ($n.PingCount) { [int]$n.PingCount } else { 10 }
    $to  = if ($n.PingTimeoutMs) { [int]$n.PingTimeoutMs } else { 1500 }

    # ---------------- 总览 ----------------
    Write-Row '@@T 网络总览'
    $active = Get-CimInstance Win32_NetworkAdapterConfiguration -ErrorAction SilentlyContinue | Where-Object { $_.IPEnabled }
    $gw = ''
    if ($active) {
        foreach ($a in $active) {
            if ($a.DefaultIPGateway) { $gw = $a.DefaultIPGateway[0]; break }
        }
    }
    Write-Row "活动网卡数 = $(if ($active) { @($active).Count } else { 0 })"
    Write-Row "默认网关 = $(if ($gw) { $gw } else { '无' })"
    Write-Row ''
    if (-not $gw) {
        Write-Row '@@WARN 没有默认网关，本机可能未接入网络'
        Write-Row ''
    }

    # ---------------- 基础连通性 ----------------
    Write-Row '@@T 连通性与丢包率'
    $targets = @()
    if ($gw) { $targets += @{ Name = '网关'; Host = $gw } }
    $targets += @{ Name = '阿里DNS'; Host = '223.5.5.5' }
    $targets += @{ Name = '公网(114)'; Host = '114.114.114.114' }
    $targets += @{ Name = '百度'; Host = 'www.baidu.com' }
    $targets += @{ Name = 'GitHub'; Host = 'github.com' }

    $pingTasks = @()
    foreach ($t in $targets) {
        $pingTasks += @{
            Name = $t.Name
            Script = {
                param($h, $c, $tm)
                $ping = New-Object System.Net.NetworkInformation.Ping
                $sent = 0; $recv = 0; $times = @()
                for ($i = 0; $i -lt $c; $i++) {
                    try {
                        $r = $ping.Send($h, $tm)
                        $sent++
                        if ($r.Status -eq 'Success') { $recv++; $times += $r.RoundtripTime }
                    } catch { $sent++ }
                }
                $ping.Dispose()
                $loss = if ($sent -gt 0) { [math]::Round((1 - $recv / $sent) * 100, 1) } else { 100 }
                $avg = if ($times.Count -gt 0) { [math]::Round(($times | Measure-Object -Average).Average, 1) } else { '' }
                $min = if ($times.Count -gt 0) { ($times | Measure-Object -Minimum).Minimum } else { '' }
                $max = if ($times.Count -gt 0) { ($times | Measure-Object -Maximum).Maximum } else { '' }
                $jit = ''
                if ($times.Count -gt 1) {
                    $s = 0; for ($i = 1; $i -lt $times.Count; $i++) { $s += [math]::Abs($times[$i] - $times[$i-1]) }
                    $jit = [math]::Round($s / ($times.Count - 1), 1)
                }
                return "$h|$sent|$recv|$loss|$min|$avg|$max|$jit"
            }
            Args = @{ h = $t.Host; c = $cnt; tm = $to }
        }
    }
    $pres = Invoke-ADParallel -Tasks $pingTasks -Threads 5 -TimeoutSec ($cnt * $to / 1000 + 30)
    Write-Row '@@TBL 目标 | 地址 | 丢包率 | 最小 | 平均 | 最大 | 抖动 | 判定'
    $lossSum = 0; $lossN = 0; $latencySum = 0; $latencyN = 0
    foreach ($r in $pres) {
        $line = ($r.Result | Where-Object { $_ -match '\|' } | Select-Object -First 1)
        if (-not $line) {
            Write-Row "| $($r.Name) | - | 100 % | - | - | - | - | 不可达 |"
            continue
        }
        $f = $line.Split('|')
        $loss = [double]$f[3]
        $verdict = if ($loss -eq 0) { '正常' } elseif ($loss -lt 5) { '轻微丢包' } elseif ($loss -lt 30) { '丢包偏高' } else { '严重丢包' }
        Write-Row "| $($r.Name) | $($f[0]) | $loss % | $($f[4]) ms | $($f[5]) ms | $($f[6]) ms | $($f[7]) ms | $verdict |"
        if ($r.Name -in '阿里DNS','公网(114)','百度') {
            $lossSum += $loss; $lossN++
            if ($f[5]) { $latencySum += [double]$f[5]; $latencyN++ }
        }
        if ($loss -ge 5) { Write-Row "@@WARN $($r.Name) 丢包率 $loss%" ; Write-Row '' }
    }
    Write-Row ''
    if ($lossN -gt 0) {
        $avgLoss = [math]::Round($lossSum / $lossN, 1)
        $avgLat = if ($latencyN -gt 0) { [math]::Round($latencySum / $latencyN, 1) } else { 0 }
        Write-Row "平均丢包率 = $avgLoss %   平均延迟 = $avgLat ms"
        $global:ADFacts['NetLossPct'] = $avgLoss
        $global:ADFacts['NetNodeLatency'] = $avgLat
        $global:ADFacts['NetOk'] = ($avgLoss -lt 50)
        Write-Row ''
    }

    # ---------------- TCP 重传 ----------------
    Write-Row '@@T TCP 连接统计 (重传视角)'
    try {
        $tcp = Get-NetTCPConnection -ErrorAction SilentlyContinue
        if ($tcp) {
            $byState = $tcp | Group-Object State | Sort-Object Count -Descending
            Write-Row '@@TBL 状态 | 连接数'
            foreach ($s in $byState) { Write-Row "| $($s.Name) | $($s.Count) |" }
            Write-Row ''
            $retrans = $tcp | Where-Object { $_.State -eq 'SynSent' -or $_.State -eq 'SynReceived' }
            if ($retrans -and @($retrans).Count -gt 0) {
                Write-Row "@@WARN 有 $(@($retrans).Count) 个 TCP 连接卡在握手阶段(疑似丢包/被拦截)"
                Write-Row ''
            }
        }
        $tcpStat = Get-NetTCPConnection -ErrorAction SilentlyContinue | Measure-Object
        $es = Get-NetAdapterStatistics -ErrorAction SilentlyContinue
        if ($es) {
            Write-Row '@@TBL 网卡 | 收到 | 发送 | 接收错误 | 发送错误 | 丢弃'
            foreach ($e in $es) {
                Write-Row "| $($e.Name) | $(Convert-ADBytes $e.ReceivedBytes 1) | $(Convert-ADBytes $e.SentBytes 1) | $($e.ReceivedPacketErrors) | $($e.OutboundPacketErrors) | $(if ($e.ReceivedDiscardedPackets) { $e.ReceivedDiscardedPackets } else { 0 }) |"
            }
            Write-Row ''
            $errNics = $es | Where-Object { $_.ReceivedPacketErrors -gt 0 -or $_.OutboundPacketErrors -gt 0 }
            foreach ($e in $errNics) { Write-Row "@@WARN 网卡 $($e.Name) 存在收发错误包，可能是线缆/驱动/交换机问题" ; Write-Row '' }
        }
        # 重传率(从 IP 统计估算)
        $ipst = Get-NetIPStatistics -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($ipst) {
            Write-Row "本机 IP 统计：转发包 $($ipst.Forwarding) · 丢弃 $($ipst.InReceivesDiscarded) 收到 / $($ipst.OutRequestsDiscarded) 发出"
            Write-Row ''
        }
    } catch {
        Write-Row "（TCP 统计读取失败: $($_.Exception.Message)）"
        Write-Row ''
    }
    # 系统级重传统计 (性能计数器)
    try {
        $tc = New-Object System.Diagnostics.PerformanceCounter('TCPv4', 'Segments Retransmitted/sec', $true)
        [void]$tc.NextValue(); Start-Sleep -Milliseconds 600
        $rt = [math]::Round($tc.NextValue(), 2)
        Write-Row "TCP 重传/秒 = $rt"
        $tc.Dispose()
        $tc2 = New-Object System.Diagnostics.PerformanceCounter('TCPv4', 'Segments Sent/sec', $true)
        [void]$tc2.NextValue(); Start-Sleep -Milliseconds 600
        $sentSeg = [math]::Round($tc2.NextValue(), 2)
        Write-Row "TCP 发送段/秒 = $sentSeg"
        if ($sentSeg -gt 0) {
            $rate = [math]::Round($rt / $sentSeg * 100, 3)
            Write-Row "估算重传率 = $rate %"
            if ($rate -gt 3) { Write-Row "@@WARN 重传率 ${rate}%，链路质量差"; Write-Row '' }
        }
        $tc2.Dispose()
        Write-Row ''
    } catch {
        Write-Row '（TCP 重传计数器不可用，已跳过）'
        Write-Row ''
    }

    # ---------------- 海内外节点 ----------------
    Write-Row '@@T 海内外节点延迟与可达性'
    $nodes = @()
    if ($n.Nodes) { $nodes = $n.Nodes }
    $nodeTasks = @()
    foreach ($nd in $nodes) {
        $h = [string]$nd.Host
        if ($h -eq '__GATEWAY__') { $h = $gw }
        if (-not $h) { continue }
        $nodeTasks += @{
            Name = [string]$nd.Name
            Script = {
                param($host_, $max, $c, $tm)
                $ping = New-Object System.Net.NetworkInformation.Ping
                $sent = 0; $recv = 0; $times = @()
                $use = [math]::Min($c, 4)
                for ($i = 0; $i -lt $use; $i++) {
                    try { $r = $ping.Send($host_, $tm); $sent++; if ($r.Status -eq 'Success') { $recv++; $times += $r.RoundtripTime } } catch { $sent++ }
                }
                $ping.Dispose()
                $avg = if ($times.Count -gt 0) { [math]::Round(($times | Measure-Object -Average).Average, 1) } else { '' }
                $loss = if ($sent -gt 0) { [math]::Round((1 - $recv / $sent) * 100, 1) } else { 100 }
                return "$host_|$avg|$loss|$max"
            }
            Args = @{ host_ = $h; max = $nd.MaxMs; c = $cnt; tm = $to }
        }
    }
    $nres = Invoke-ADParallel -Tasks $nodeTasks -Threads 6 -TimeoutSec 120
    Write-Row '@@TBL 节点 | 主机 | 平均延迟 | 丢包 | 阈值 | 判定'
    $nodeDict = @{}
    foreach ($r in $nres) {
        $line = ($r.Result | Where-Object { $_ -match '\|' } | Select-Object -First 1)
        if (-not $line) { Write-Row "| $($r.Name) | - | - | 100 % | - | 不可达 |"; continue }
        $f = $line.Split('|')
        $avg = $f[1]; $loss = [double]$f[2]; $max = [double]$f[3]
        $verdict = '正常'
        if (-not $avg) { $verdict = '不可达' }
        elseif ([double]$avg -gt $max) { $verdict = '延迟超标' }
        if ($loss -ge 20) { $verdict = '丢包严重' }
        Write-Row "| $($r.Name) | $($f[0]) | $(if ($avg) { "$avg ms" } else { '-' }) | $loss % | $max ms | $verdict |"
        $nodeDict[$r.Name] = @{ Avg = $avg; Loss = $loss }
        if ($verdict -ne '正常') { Write-Row "@@WARN 节点 $($r.Name)：$verdict" ; Write-Row '' }
    }
    Write-Row ''
    # 汇总海内外
    $cn = @('百度','哔哩哔哩','腾讯云','阿里 DNS','腾讯 DNS')
    $ov = @('GitHub','Cloudflare','Google','微软','Steam','NuGet/微软源')
    $cnAvg = @(); $ovAvg = @()
    foreach ($k in $nodeDict.Keys) {
        $v = $nodeDict[$k]
        if (-not $v.Avg) { continue }
        if ($cn -contains $k) { $cnAvg += [double]$v.Avg }
        if ($ov -contains $k) { $ovAvg += [double]$v.Avg }
    }
    if ($cnAvg.Count -gt 0) { Write-Row "国内节点平均延迟 = $([math]::Round(($cnAvg | Measure-Object -Average).Average, 1)) ms" }
    if ($ovAvg.Count -gt 0) { Write-Row "海外节点平均延迟 = $([math]::Round(($ovAvg | Measure-Object -Average).Average, 1)) ms" }
    Write-Row ''

    # ---------------- 常用网站 ----------------
    Write-Row '@@T 知名/常用网站可达性 (HTTPS)'
    $sites = @()
    if ($n.Websites) { $sites = $n.Websites }
    $siteTasks = @()
    foreach ($s in $sites) {
        $siteTasks += @{
            Name = $s
            Script = {
                param($u)
                $sw = [System.Diagnostics.Stopwatch]::StartNew()
                $status = 0; $err = ''; $server = ''
                try {
                    [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.SecurityProtocolType]::Tls12
                    $req = [System.Net.HttpWebRequest]::Create($u)
                    $req.Method = 'GET'
                    $req.Timeout = 12000
                    $req.ReadWriteTimeout = 12000
                    $req.UserAgent = 'Mozilla/5.0 AutoDiag/1.0'
                    $req.AllowAutoRedirect = $true
                    $resp = $req.GetResponse()
                    $status = [int]$resp.StatusCode
                    $server = [string]$resp.Headers['Server']
                    $resp.Close()
                } catch [System.Net.WebException] {
                    $err = $_.Exception.Message
                    if ($_.Exception.Response) { try { $status = [int]$_.Exception.Response.StatusCode } catch { } }
                } catch {
                    $err = $_.Exception.Message
                }
                $sw.Stop()
                return "$u|$status|$($sw.ElapsedMilliseconds)|$server|$($err -replace '\|',' ')"
            }
            Args = @{ u = $s }
        }
    }
    $sres = Invoke-ADParallel -Tasks $siteTasks -Threads 6 -TimeoutSec 90
    Write-Row '@@TBL 网站 | 状态码 | 耗时 | 服务器 | 判定'
    $okCnt = 0
    foreach ($r in $sres) {
        $line = ($r.Result | Where-Object { $_ -match '\|' } | Select-Object -First 1)
        if (-not $line) { Write-Row "| $($r.Name) | - | - | - | 无法访问 |"; continue }
        $f = $line.Split('|')
        $st = [int]$f[1]
        $ok = ($st -ge 200 -and $st -lt 400)
        if ($ok) { $okCnt++ }
        $verdict = if ($ok) { '正常' } elseif ($st -gt 0) { "HTTP $st" } else { '无法访问' }
        $host_ = ([uri]$r.Name).Host
        Write-Row "| $host_ | $(if ($st -gt 0) { $st } else { '-' }) | $($f[2]) ms | $($f[3]) | $verdict |"
        if (-not $ok) { Write-Row "@@WARN $host_ 状态 $verdict" ; Write-Row '' }
    }
    Write-Row ''
    Write-Row "网站可达 = $okCnt / $($sres.Count)"
    Write-Row ''

    # ---------------- DNS ----------------
    Write-Row '@@T DNS 解析'
    try {
        $dnsServers = Get-DnsClientServerAddress -ErrorAction SilentlyContinue | Where-Object { $_.ServerAddresses }
        Write-Row '@@TBL 接口 | DNS 服务器'
        foreach ($d in $dnsServers) { Write-Row "| $($d.InterfaceAlias) | $(($d.ServerAddresses) -join ', ') |" }
        Write-Row ''
    } catch { }
    $dnsDomains = @()
    if ($n.DnsTestDomains) { $dnsDomains = $n.DnsTestDomains }
    Write-Row '@@TBL 域名 | 解析结果 | 耗时 | 判定'
    foreach ($d in $dnsDomains) {
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $ips = @()
        $okDns = $false
        try {
            $res = Resolve-DnsName -Name $d -Type A -DnsOnly -ErrorAction Stop
            $ips = @($res | Where-Object { $_.IPAddress } | ForEach-Object { $_.IPAddress })
            $okDns = $ips.Count -gt 0
        } catch {
            try {
                $ips = @([System.Net.Dns]::GetHostAddresses($d) | ForEach-Object { $_.IPAddressToString })
                $okDns = $ips.Count -gt 0
            } catch { }
        }
        $sw.Stop()
        Write-Row "| $d | $(if ($ips.Count -gt 0) { ($ips | Select-Object -First 3) -join ', ' } else { '-' }) | $($sw.ElapsedMilliseconds) ms | $(if ($okDns) { '正常' } else { '解析失败' }) |"
        if (-not $okDns) { Write-Row "@@WARN 域名 $d 解析失败，DNS 可能有问题" ; Write-Row '' }
    }
    Write-Row ''

    # ---------------- 端口 / 服务 ----------------
    Write-Row '@@T 端口与服务连通性'
    $pc = @()
    if ($n.PortChecks) { $pc = $n.PortChecks }
    Write-Row '@@TBL 类型 | 主机 | 端口 | 说明 | 结果 | 耗时 | 判定'
    foreach ($p in $pc) {
        $kind = ''
        $h = ''
        $port = 0
        $note = ''
        try { if ($p.Kind) { $kind = [string]$p.Kind } } catch { }
        try { if ($p.Host) { $h = [string]$p.Host } } catch { }
        try { if ($p.Port) { $port = [int]$p.Port } } catch { }
        try { if ($p.Note) { $note = [string]$p.Note } } catch { }
        if ($port -le 0) { continue }
        if ($kind -eq 'local') {
            $listening = $false
            try {
                $listening = [bool](Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction SilentlyContinue)
            } catch {
                $listening = [bool]((netstat -ano 2>$null | Select-String ":$port\s" | Select-String 'LISTENING'))
            }
            Write-Row "| 本机 | $h | $port | $note | $(if ($listening) { '监听中' } else { '未监听' }) | - | $(if ($listening) { '正常' } else { '未监听' }) |"
        } else {
            $r = Test-ADTcpPort -HostName $h -Port $port -TimeoutMs 3000
            Write-Row "| 远程 | $h | $port | $note | $(if ($r.Ok) { '可连' } else { '不可连' }) | $($r.Ms) ms | $(if ($r.Ok) { '正常' } else { '异常' }) |"
            if (-not $r.Ok) { Write-Row "@@WARN 远程端口 $h`:$port 不可达 ($($r.Error))" ; Write-Row '' }
        }
    }
    Write-Row ''

    # 监听端口总览
    Write-Row '@@T 本机监听端口 (前 40 条)'
    try {
        $listen = Get-NetTCPConnection -State Listen -ErrorAction SilentlyContinue | Sort-Object LocalPort
        if ($listen) {
            Write-Row '@@TBL 端口 | 地址 | 进程 | PID | 防火墙暴露面'
            $i = 0
            foreach ($l in $listen) {
                if ($i -ge 40) { break }
                $pn = '-'
                try { $pn = (Get-Process -Id $l.OwningProcess -ErrorAction SilentlyContinue).ProcessName } catch { }
                $expose = if ($l.LocalAddress -in '0.0.0.0','::') { '所有网卡' } else { '仅本机' }
                Write-Row "| $($l.LocalPort) | $($l.LocalAddress) | $pn | $($l.OwningProcess) | $expose |"
                $i++
            }
            Write-Row ''
            Write-Row "@@NOTE 共 $(@($listen).Count) 个监听端口，仅列出前 40 条"
            Write-Row ''
            $exposed = @($listen | Where-Object { $_.LocalAddress -in '0.0.0.0','::' })
            if ($exposed.Count -gt 15) {
                Write-Row "@@WARN 有 $($exposed.Count) 个端口监听在所有网卡上，局域网内可能被访问"
                Write-Row ''
            }
        }
    } catch {
        Write-Row "（端口列表读取失败: $($_.Exception.Message)）"
        Write-Row ''
    }

    # ---------------- hosts ----------------
    Write-Row '@@T hosts 文件状态'
    try {
        $hostsPath = Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'
        if (Test-Path -LiteralPath $hostsPath) {
            $fi = Get-Item -LiteralPath $hostsPath
            Write-Row "路径 = $hostsPath"
            Write-Row "大小 = $($fi.Length) 字节"
            Write-Row "最后修改 = $($fi.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss'))"
            $hash = (Get-FileHash -LiteralPath $hostsPath -Algorithm SHA256).Hash
            Write-Row "SHA256 = $hash"
            $global:ADFacts['HostsHash'] = $hash
            $lines = Get-Content -LiteralPath $hostsPath -ErrorAction SilentlyContinue
            $active = @($lines | Where-Object { $_.Trim() -and -not $_.Trim().StartsWith('#') })
            Write-Row "有效条目数 = $($active.Count)"
            if ($active.Count -gt 0) {
                Write-Row '@@TBL 条目'
                foreach ($a in ($active | Select-Object -First 30)) { Write-Row "| $a |" }
                Write-Row ''
            }
            $susp = @($active | Where-Object { $_ -match '(?i)(taobao|jd\.com|alipay|qq\.com|weixin|microsoft|windowsupdate|adobe|360|huorong)' })
            if ($susp.Count -gt 0) {
                Write-Row "@@WARN hosts 中有 $($susp.Count) 条涉及常见服务域名的条目，可能影响更新或安全软件"
                Write-Row ''
            }
            if ($fi.LastWriteTime -gt (Get-Date).AddDays(-3)) {
                Write-Row '@@NOTE hosts 最近 3 天内被修改过，若不是你自己改的请留意。'
                Write-Row ''
            }
        }
    } catch {
        Write-Row "（hosts 读取失败: $($_.Exception.Message)）"
        Write-Row ''
    }

    # ---------------- 代理 ----------------
    Write-Row '@@T 代理设置'
    try {
        $ie = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -ErrorAction SilentlyContinue
        if ($ie) {
            Write-Row "启用代理 = $($ie.ProxyEnable)"
            Write-Row "代理服务器 = $(if ($ie.ProxyServer) { $ie.ProxyServer } else { '无' })"
            Write-Row "绕过列表 = $(if ($ie.ProxyOverride) { $ie.ProxyOverride } else { '无' })"
            $global:ADFacts['ProxyOn'] = [bool]($ie.ProxyEnable -eq 1)
        }
        $envProxy = @($env:HTTP_PROXY, $env:HTTPS_PROXY, $env:ALL_PROXY) | Where-Object { $_ }
        Write-Row "环境变量代理 = $(if ($envProxy) { $envProxy -join ', ' } else { '无' })"
        Write-Row ''
    } catch { }

    # ---------------- 路由 ----------------
    Write-Row '@@T 路由表 (主要项)'
    try {
        $routes = Get-NetRoute -ErrorAction SilentlyContinue | Sort-Object -Property RouteMetric
        $def = $routes | Where-Object { $_.DestinationPrefix -eq '0.0.0.0/0' }
        if ($def) {
            Write-Row '@@TBL 目标 | 下一跳 | 接口 | 度量'
            foreach ($r in $def) { Write-Row "| $($r.DestinationPrefix) | $($r.NextHop) | $($r.InterfaceAlias) | $($r.RouteMetric) |" }
            Write-Row ''
            if (@($def).Count -gt 1) {
                Write-Row "@@NOTE 有 $(@($def).Count) 条默认路由，可能影响分流/代理软件工作方式。"
                Write-Row ''
            }
        }
    } catch { }

    # ---------------- traceroute ----------------
    if ($n.TracerouteTo) {
        Write-Row "@@T 到 $($n.TracerouteTo) 的路由跳数"
        $maxHops = if ($n.TracerouteMaxHops) { [int]$n.TracerouteMaxHops } else { 12 }
        try {
            $tr = & tracert -h $maxHops -w 800 -d $n.TracerouteTo 2>&1 | Out-String
            foreach ($l in ($tr -split "`r?`n")) { if ($l.Trim()) { Write-Row $l.Trim() } }
            Write-Row ''
        } catch {
            Write-Row "（tracert 执行失败）"
            Write-Row ''
        }
    }
}
