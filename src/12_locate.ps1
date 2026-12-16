# ============================================================
#  模块 12 —— 全盘软件定位
#  解决"软件装在别的盘、不在 PATH 里，导致误报缺失"的问题
#    · 扫描各盘常见安装目录建立 exe 索引（约 1 秒）
#    · 索引缓存到 state\exe-index.json，24 小时内复用
#    · 按名称模糊匹配，输出真实路径 + 版本
# ============================================================

$script:ADExeIndex = $null
$script:ADExeIndexTime = [datetime]::MinValue

function Get-ADExeIndexPath {
    return (Join-Path $AD.State 'exe-index.json')
}

# ---------- 建立索引 ----------
function Build-ADExeIndex {
    param([switch]$Force)

    $cache = Get-ADExeIndexPath
    $maxAgeHours = 24

    # 用缓存
    if (-not $Force -and (Test-Path -LiteralPath $cache)) {
        try {
            $fi = Get-Item -LiteralPath $cache
            if (((Get-Date) - $fi.LastWriteTime).TotalHours -lt $maxAgeHours) {
                $raw = [System.IO.File]::ReadAllText($cache, [System.Text.Encoding]::UTF8)
                $data = $raw | ConvertFrom-Json
                $script:ADExeIndex = @{}
                foreach ($p in $data.PSObject.Properties) {
                    $arr = New-Object System.Collections.Generic.List[object]
                    foreach ($item in @($p.Value)) {
                        # 缓存里可能是纯字符串路径, 也可能带对象, 统一成对象
                        $pathStr = ''
                        $verStr = ''
                        if ($item -is [string]) { $pathStr = $item }
                        elseif ($null -ne $item) {
                            if ($item.PSObject.Properties['Path']) { $pathStr = [string]$item.Path }
                            if ($item.PSObject.Properties['Ver']) { $verStr = [string]$item.Ver }
                        }
                        if (-not $pathStr) { continue }
                        $arr.Add([pscustomobject]@{ Path = $pathStr; Ver = $verStr; Size = 0 })
                    }
                    if ($arr.Count -gt 0) { $script:ADExeIndex[$p.Name] = $arr }
                }
                $script:ADExeIndexTime = $fi.LastWriteTime
                return $script:ADExeIndex
            }
        } catch { }
    }

    # 重新扫描: 各盘的常见安装目录
    $drives = @()
    try {
        $drives = Get-PSDrive -PSProvider FileSystem -ErrorAction SilentlyContinue |
            Where-Object { $_.Used -ne $null -and $_.Root -match '^[A-Z]:' } |
            ForEach-Object { $_.Root.TrimEnd('\') }
    } catch { }
    if (-not $drives -or $drives.Count -eq 0) {
        $drives = @('C:','D:','E:','F:','G:','H:','I:','J:','K:')
    }

    $subDirs = @('Program Files','Program Files (x86)','Programs','Apps','Tools','Software','PortableApps')
    $userSubs = @('AppData\Local\Programs','AppData\Local\Apps','AppData\Roaming')

    $roots = New-Object System.Collections.Generic.List[string]
    foreach ($d in $drives) {
        foreach ($s in $subDirs) {
            $p = Join-Path $d $s
            if (Test-Path -LiteralPath $p) { $roots.Add($p) }
        }
        # 用户目录（各盘都可能存在 Users\xxx）
        foreach ($u in @('Users')) {
            $up = Join-Path $d $u
            if (-not (Test-Path -LiteralPath $up)) { continue }
            try {
                $users = Get-ChildItem -LiteralPath $up -Directory -ErrorAction SilentlyContinue | Select-Object -First 5
                foreach ($uu in $users) {
                    foreach ($s in $userSubs) {
                        $p = Join-Path $uu.FullName $s
                        if (Test-Path -LiteralPath $p) { $roots.Add($p) }
                    }
                }
            } catch { }
        }
    }

    $index = @{}
    foreach ($r in $roots) {
        try {
            # 限制深度 4 层, 跳过常见的大而无用目录, 避免几十秒的递归
            $files = Get-ChildItem -LiteralPath $r -Filter '*.exe' -Recurse -File -Force -Depth 4 -ErrorAction SilentlyContinue |
                Where-Object {
                    $_.FullName -notmatch '(?i)\\(Cache|caches|CacheStorage|GPUCache|Code Cache|node_modules|\.git|__pycache__|Temp|tmp|Logs|logs|Backup|backup|Crashpad|crashpad|Installer|installer)\\|^$'
                }
            foreach ($f in $files) {
                $key = $f.BaseName.ToLower()
                if (-not $index.ContainsKey($key)) { $index[$key] = New-Object System.Collections.Generic.List[object] }
                # 记录路径 + 版本，最多保留 3 条同名
                if ($index[$key].Count -lt 3) {
                    $ver = ''
                    try {
                        $fvi = $f.VersionInfo
                        if ($fvi) { $ver = [string]$fvi.FileVersion }
                    } catch { }
                    $index[$key].Add([pscustomobject]@{ Path = $f.FullName; Ver = $ver; Size = $f.Length })
                }
            }
        } catch { }
    }

    $script:ADExeIndex = $index
    $script:ADExeIndexTime = Get-Date

    # 落盘
    try {
        $out = [ordered]@{}
        foreach ($k in $index.Keys) {
            $out[$k] = @($index[$k] | ForEach-Object { $_.Path })
        }
        $dir = Split-Path -Parent $cache
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        ($out | ConvertTo-Json -Depth 4 -Compress) | Set-Content -LiteralPath $cache -Encoding UTF8
    } catch { }

    return $script:ADExeIndex
}

# ---------- 按名称查 ----------
function Find-ADExeByName {
    param([string]$Name, [int]$Max = 3, [switch]$ExactOnly)
    if (-not $script:ADExeIndex) { Build-ADExeIndex | Out-Null }
    $hits = New-Object System.Collections.Generic.List[object]
    $key = $Name.ToLower()
    # 1) 精确名
    if ($script:ADExeIndex.ContainsKey($key)) {
        foreach ($x in $script:ADExeIndex[$key]) { $hits.Add($x) }
        return ,@($hits | Select-Object -First $Max)
    }
    if ($ExactOnly) { return ,@() }
    # 2) 前缀匹配(比包含更准, 比如 code -> Code.exe / codex 而不是 WeMailNode)
    $prefix = @()
    foreach ($k in $script:ADExeIndex.Keys) {
        if ($k.StartsWith($key)) {
            foreach ($x in $script:ADExeIndex[$k]) { $prefix += $x }
        }
    }
    if ($prefix.Count -gt 0) {
        foreach ($x in ($prefix | Select-Object -First ($Max * 4))) { $hits.Add($x) }
        return ,@($hits | Select-Object -First $Max)
    }
    # 3) 包含(最后兜底)
    foreach ($k in $script:ADExeIndex.Keys) {
        if ($k -like "*$key*") {
            foreach ($x in $script:ADExeIndex[$k]) { $hits.Add($x) }
            if ($hits.Count -ge 10) { break }
        }
    }
    return ,@($hits | Select-Object -First $Max)
}

function Invoke-ADModule-Locate {
    param($Cfg)

    $firstVs = $null
    $vsInsts = @()
    Write-Row '@@T 索引说明'
    Write-Row '  扫描各盘常见安装目录（Program Files / AppData\Local\Programs 等），'
    Write-Row '  解决"软件装在其他盘、不在 PATH 里"导致的误报缺失。'
    Write-Row ''

    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $idx = Build-ADExeIndex
    $sw.Stop()
    $count = if ($idx) { $idx.Count } else { 0 }
    $cached = ((Get-Date) - $script:ADExeIndexTime).TotalSeconds -lt 3

    Write-Row "@@T 索引状态"
    Write-Row "  可执行文件条目 = $count"
    Write-Row "  扫描耗时 = $($sw.ElapsedMilliseconds) ms $(if ($cached -and $count -gt 0) { '（使用缓存）' } else { '' })"
    Write-Row "  索引文件 = $(Get-ADExeIndexPath)"
    Write-Row ''

    # ---------- 重点软件重新定位 ----------
    # ---------- Visual Studio 专项(vswhere 精准定位) ----------
    # 先做这个, 这样主表里 VS 就不会显示"未找到"
    $vsInsts = @()
    $vswhere = 'C:\Program Files (x86)\Microsoft Visual Studio\Installer\vswhere.exe'
    if (Test-Path -LiteralPath $vswhere) {
        $r = Invoke-ADNative -FilePath $vswhere -Arguments @('-all','-prerelease','-products','*') -TimeoutMs 25000
        if ($r.Ok -and $r.Out.Trim()) {
            $blocks = ($r.Out -split "`r?`n`r?`n") | Where-Object { $_ -match 'instanceId|installationPath' }
            foreach ($b in $blocks) {
                $o = [ordered]@{}
                foreach ($ln in ($b -split "`r?`n")) {
                    $m = [regex]::Match($ln, '^([A-Za-z][A-Za-z0-9_]*):\s*(.*)$')
                    if ($m.Success) { $o[$m.Groups[1].Value] = $m.Groups[2].Value.Trim() }
                }
                if ($o.Contains('installationPath')) { $vsInsts += [pscustomobject]$o }
            }
        }
    }
    # 把 VS 结果并入 found, 供主表使用
    $firstVs = $null
    if ($vsInsts.Count -gt 0) {
        $firstVs = $vsInsts[0]
    }
    Write-Row '@@T 跨盘软件定位'
    $targets = @(
        @{ Name = 'Visual Studio'; Key = 'devenv'; Note = 'IDE 主程序' }
        @{ Name = 'VirtualBox';    Key = 'VirtualBox'; Note = '虚拟机' }
        @{ Name = 'VBoxManage';    Key = 'VBoxManage'; Note = '命令行' }
        @{ Name = 'Notepad++';     Key = 'notepad++'; Note = '编辑器' }
        @{ Name = 'CPU-Z';         Key = 'cpuz'; Note = '硬件检测' }
        @{ Name = 'WPS Office';    Key = 'wps'; Note = '办公' }
        @{ Name = 'Qwen CLI';      Key = 'qwen'; Note = 'AI 命令行' }
        @{ Name = '7-Zip';         Key = '7z'; Note = '压缩' }
        @{ Name = 'Git';           Key = 'git'; Note = '版本控制' }
        @{ Name = 'VS Code';       Key = 'code'; Note = '编辑器' }
        @{ Name = 'Node.js';       Key = 'node'; Note = '运行时' }
        @{ Name = 'PowerShell 7';  Key = 'pwsh'; Note = 'shell' }
    )
    $rows = @()
    $found = @()
    $missing = @()
    foreach ($t in $targets) {
        # Visual Studio 用 vswhere 的结果(它装得很深, 索引扫不到)
        if ($t.Name -eq 'Visual Studio' -and $firstVs) {
            $vsPath = ''
            try { if ($firstVs.PSObject.Properties['productPath']) { $vsPath = [string]$firstVs.productPath } } catch { }
            $vsVer = ''
            try { if ($firstVs.PSObject.Properties['installationVersion']) { $vsVer = [string]$firstVs.installationVersion } } catch { }
            if (-not $vsPath) {
                try { $vsPath = (Join-Path ([string]$firstVs.installationPath) 'Common7\IDE\devenv.exe') } catch { }
            }
            $rows += "| $($t.Name) | 已定位 | $vsVer | $vsPath |"
            $found += [pscustomobject]@{ Name = $t.Name; Path = $vsPath; Ver = $vsVer; Note = $t.Note }
            continue
        }
        $hits = Find-ADExeByName -Name $t.Key -Max 4
        # 严格校验: 文件名必须以关键字开头(避免 node -> WeMailNode 这类误匹配)
        $valid = @()
        foreach ($h in $hits) {
            $bn = [System.IO.Path]::GetFileNameWithoutExtension($h.Path).ToLower()
            if ($bn -eq $t.Key.ToLower() -or $bn.StartsWith($t.Key.ToLower())) { $valid += $h }
        }
        if ($valid.Count -gt 0) {
            $h = $valid[0]
            $ver = ''
            if ($h.PSObject.Properties['Ver']) { $ver = [string]$h.Ver }
            if (-not $ver) {
                try { $ver = (Get-Item -LiteralPath $h.Path -ErrorAction SilentlyContinue).VersionInfo.FileVersion } catch { }
            }
            $rows += "| $($t.Name) | 已定位 | $ver | $($h.Path) |"
            $found += [pscustomobject]@{ Name = $t.Name; Path = $h.Path; Ver = $ver; Note = $t.Note }
        } else {
            $rows += "| $($t.Name) | 未找到 | - | - |"
            $missing += $t.Name
        }
    }
    Write-Row '@@TBL 软件 | 结果 | 版本 | 实际路径'
    foreach ($r in $rows) { Write-Row $r }
    Write-Row ''
    Write-Row "@@NOTE 已定位 $(@($found).Count) 个，未找到 $(@($missing).Count) 个"
    if ($missing.Count -gt 0) { Write-Row "  未找到: $($missing -join ', ')" }
    Write-Row ''

    # ---------- 已定位软件的实测信息 ----------
    Write-Row '@@T 已定位软件的实际可用性'
    foreach ($f in $found) {
        try {
            $fx = Get-Item -LiteralPath $f.Path -ErrorAction SilentlyContinue
            if (-not $fx) { continue }
            $sizeMb = [math]::Round($fx.Length / 1MB, 1)
            $ver = $f.Ver
            if (-not $ver) { $ver = $fx.VersionInfo.FileVersion }
            $company = ''
            try { $company = $fx.VersionInfo.CompanyName } catch { }
            Write-Row "  $($f.Name)  v$ver  $sizeMb MB  $company"
            Write-Row "    路径: $($f.Path)"
        } catch { }
    }
    Write-Row ''

    # ---------- VirtualBox 版本实测 ----------
    $vb = Find-ADExeByName -Name 'VBoxManage' -Max 1
    if ($vb -and $vb.Count -gt 0) {
        Write-Row '@@T VirtualBox 实测'
        $r = Invoke-ADNative -FilePath $vb[0].Path -Arguments @('--version') -TimeoutMs 15000
        if ($r.Ok) {
            Write-Row "  版本 = $($r.Out.Trim())"
            $r2 = Invoke-ADNative -FilePath $vb[0].Path -Arguments @('list','vms') -TimeoutMs 20000
            if ($r2.Ok) {
                $vms = @($r2.Out -split "`r?`n" | Where-Object { $_.Trim() })
                Write-Row "  虚拟机 = $($vms.Count) 台"
                foreach ($v in ($vms | Select-Object -First 10)) {
                    Write-Row "    · $($v -replace '^\s*"|".*$','')  $(if ($v -match 'running') { '[运行中]' } else { '' })"
                }
            }
            $r3 = Invoke-ADNative -FilePath $vb[0].Path -Arguments @('list','hostinfo') -TimeoutMs 20000
            if ($r3.Ok) {
                foreach ($l in ($r3.Out -split "`r?`n")) {
                    if ($l -match '(ProcessorCount|MemorySize|MemoryAvailable|VirtualizationEnabled|VT-x|AMD-V)') {
                        Write-Row "  $($l.Trim())"
                    }
                }
            }
        } else {
            Write-Row '  （VBoxManage 执行失败）'
        }
        Write-Row ''
    }

    # ---------- CPU-Z 路径登记 ----------
    Write-Row '@@T CPU-Z 联动'
    $cz = Find-ADExeByName -Name 'cpuz' -Max 1
    if ($cz -and $cz.Count -gt 0) {
        Write-Row "  已找到 CPU-Z: $($cz[0].Path)"
        $czVer = ''
        try { $czVer = (Get-Item -LiteralPath $cz[0].Path).VersionInfo.FileVersion } catch { }
        Write-Row "  版本 = $czVer"
        # 调用 CPU-Z 生成报告
        $czDir = Split-Path -Parent $cz[0].Path
        $tmpReport = Join-Path $AD.Temp ("cpuz_{0}.txt" -f (Get-Date -Format 'HHmmss'))
        try {
            $r = Invoke-ADNative -FilePath $cz[0].Path -Arguments @("-txt=$tmpReport") -TimeoutMs 25000
            Start-Sleep -Milliseconds 800
            if (Test-Path -LiteralPath $tmpReport) {
                $lines = Get-Content -LiteralPath $tmpReport -Encoding UTF8 -ErrorAction SilentlyContinue
                Write-Row "  已生成 CPU-Z 报告 = $(@($lines).Count) 行"
                Write-Row '@@TBL CPU-Z 摘要'
                $keep = @()
                foreach ($l in $lines) {
                    if ($l -match '(Processor|CPU|Core|Cores|Threads|Package|Technology|Voltage|Specification|Family|Model|Stepping|Ext\.|L1|L2|L3|Chipset|Mainboard|BIOS|Memory|Type|Size|Channel|DRAM|NB|SB)') {
                        $keep += $l.Trim()
                    }
                }
                foreach ($k in ($keep | Select-Object -First 30)) { Write-Row "| $k |" }
                Write-Row ''
                Remove-Item -LiteralPath $tmpReport -Force -ErrorAction SilentlyContinue
            } else {
                Write-Row '  （CPU-Z 未生成报告，可能需要手动关闭它）'
            }
        } catch {
            Write-Row "  （CPU-Z 调用失败: $($_.Exception.Message)）"
        }
    } else {
        Write-Row '  （未找到 CPU-Z）'
    }
    Write-Row ''

    # ---------- 索引里的重点目录 ----------
    Write-Row '@@T 各盘软件目录分布'
    try {
        $drives = Get-PSDrive -PSProvider FileSystem -ErrorAction SilentlyContinue | Where-Object { $_.Used -ne $null }
        $rows2 = @()
        foreach ($d in $drives) {
            $pf = Join-Path $d.Root 'Program Files'
            $pf86 = Join-Path $d.Root 'Program Files (x86)'
            $cnt = 0
            foreach ($p in @($pf, $pf86)) {
                if (Test-Path -LiteralPath $p) {
                    try { $cnt += @(Get-ChildItem -LiteralPath $p -Directory -ErrorAction SilentlyContinue).Count } catch { }
                }
            }
            if ($cnt -gt 0) {
                $rows2 += "| $($d.Root) | $cnt | $(Convert-ADToGb ([double]$d.Used)) GB / $(Convert-ADToGb ([double]$d.Free)) GB 可用 |"
            }
        }
        Write-Row '@@TBL 磁盘 | 软件目录数 | 空间'
        foreach ($r in $rows2) { Write-Row $r }
        Write-Row ''
    } catch { }
}
