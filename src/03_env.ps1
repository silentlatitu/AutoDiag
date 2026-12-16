# ============================================================
#  模块 03 —— 环境胜任度 (开发 / 游戏 / 办公)
#  扫描各层依赖, 再对照 Profiles 打分
# ============================================================

function Get-ADDevEnvironment {
    $e = [ordered]@{}
    $e['Node'] = $null; $e['pnpm'] = $null; $e['npm'] = $null; $e['yarn'] = $null
    $e['Python'] = $null; $e['pip'] = $null; $e['conda'] = $null
    $e['Java'] = $null; $e['dotnet'] = $null; $e['GCC/MinGW'] = $null; $e['MSVC(cl)'] = $null
    $e['Rust'] = $null; $e['Go'] = $null; $e['CMake'] = $null; $e['Ninja'] = $null
    $e['Git'] = $null; $e['Docker'] = $null; $e['WSL'] = $null; $e['PowerShell7'] = $null

    $probe = @(
        @{ K = 'Node'; Cmd = 'node'; Args = @('--version') },
        @{ K = 'pnpm'; Cmd = 'pnpm'; Args = @('--version') },
        @{ K = 'npm'; Cmd = 'npm'; Args = @('--version') },
        @{ K = 'yarn'; Cmd = 'yarn'; Args = @('--version') },
        @{ K = 'Python'; Cmd = 'python'; Args = @('--version') },
        @{ K = 'pip'; Cmd = 'pip'; Args = @('--version') },
        @{ K = 'conda'; Cmd = 'conda'; Args = @('--version') },
        @{ K = 'Java'; Cmd = 'java'; Args = @('-version') },
        @{ K = 'dotnet'; Cmd = 'dotnet'; Args = @('--version') },
        @{ K = 'GCC/MinGW'; Cmd = 'gcc'; Args = @('--version') },
        @{ K = 'MSVC(cl)'; Cmd = 'cl'; Args = @() },
        @{ K = 'Rust'; Cmd = 'cargo'; Args = @('--version') },
        @{ K = 'Go'; Cmd = 'go'; Args = @('version') },
        @{ K = 'CMake'; Cmd = 'cmake'; Args = @('--version') },
        @{ K = 'Ninja'; Cmd = 'ninja'; Args = @('--version') },
        @{ K = 'Git'; Cmd = 'git'; Args = @('--version') },
        @{ K = 'Docker'; Cmd = 'docker'; Args = @('--version') },
        @{ K = 'WSL'; Cmd = 'wsl'; Args = @('--list', '--quiet') },
        @{ K = 'PowerShell7'; Cmd = 'pwsh'; Args = @('-NoLogo', '-Command', '$PSVersionTable.PSVersion.ToString()') }
    )
    foreach ($p in $probe) {
        $exe = Get-Command $p.Cmd -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($exe) {
            $r = Invoke-ADNative -FilePath $exe.Source -Arguments $p.Args -TimeoutMs 6000
            $ver = ''
            $txt = ($r.Out + "`n" + $r.Err).Trim()
            if ($txt) {
                $lines = @($txt -split "`r?`n" | Where-Object { $_.Trim() })
                if ($lines.Count -gt 0) { $ver = $lines[0].Trim() }
            }
            if (-not $ver) { $ver = '已安装(版本未知)' }
            $e[$p.K] = [pscustomobject]@{ Path = $exe.Source; Version = $ver; Ok = $true }
        } else {
            $e[$p.K] = [pscustomobject]@{ Path = ''; Version = ''; Ok = $false }
        }
    }
    return $e
}

function Get-ADSoftwarePresence {
    param($SoftwareRules)
    $list = [System.Collections.Generic.List[object]]::new()
    foreach ($rule in $SoftwareRules) {
        $name = [string]$rule.Name
        $found = $null
        $ver = ''
        foreach ($p in $rule.Probe) {
            $pp = Resolve-ADPath $p
            if (-not $pp) { continue }
            if ($pp.StartsWith('cmd=')) {
                $cmd = Get-Command $pp.Substring(4) -ErrorAction SilentlyContinue | Select-Object -First 1
                if ($cmd) { $found = $cmd.Source; break }
            }
            elseif ($pp -match '[\*\?]') {
                try {
                    $hits = Get-Item -Path $pp -ErrorAction SilentlyContinue
                    if ($hits) { $found = ($hits | Select-Object -First 1).FullName; break }
                } catch { }
            }
            elseif (Test-Path -LiteralPath $pp) {
                $found = $pp; break
            }
            else {
                $cmd = Get-Command $pp -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
                if ($cmd) { $found = $cmd.Source; break }
            }
        }
        # 兜底: PATH 里没有 -> 查全盘索引(软件可能装在别的盘)
        if (-not $found) {
            try {
                if (Get-Command Find-ADExeByName -ErrorAction SilentlyContinue) {
                    $idxHit = Find-ADExeByName -Name $name -Max 1
                    if (-not $idxHit -or $idxHit.Count -eq 0) {
                        # 用 Probe 里最后一个路径的文件名再试一次
                        $probeName = ''
                        foreach ($pp2 in $rule.Probe) {
                            $s2 = [string]$pp2
                            $m2 = [regex]::Match($s2, '([\w\.\-]+?)(\.exe|\*)?$')
                            if ($m2.Success) { $probeName = $m2.Groups[1].Value; break }
                        }
                        if ($probeName) { $idxHit = Find-ADExeByName -Name $probeName -Max 1 }
                    }
                    if ($idxHit -and $idxHit.Count -gt 0) {
                        $found = $idxHit[0].Path
                    }
                }
            } catch { }
        }
        # 版本
        if ($found -and $found -match '\.exe$') {
            try {
                $vi = (Get-Item -LiteralPath $found).VersionInfo
                if ($vi.FileVersion) { $ver = $vi.FileVersion } elseif ($vi.ProductVersion) { $ver = $vi.ProductVersion }
            } catch { }
        }
        $list.Add([pscustomobject]@{
            Name = $name; Found = $found; Version = $ver
            Ok = [bool]$found
            Mode = if ($rule.Mode) { [string]$rule.Mode } else { 'Info' }
        })
    }
    return ,$list
}

function Get-ADScoreColor {
    param([double]$Pct)
    if ($Pct -ge 85) { return '达标' }
    if ($Pct -ge 60) { return '临界' }
    return '不足'
}

function Invoke-ADModule-Env {
    param($Cfg)

    # ---------------- 开发环境 ----------------
    Write-Row '@@T 开发环境 · 工具链'
    $dev = Get-ADDevEnvironment
    Write-Row '@@TBL 工具 | 状态 | 版本 | 路径'
    foreach ($k in $dev.Keys) {
        $v = $dev[$k]
        $st = if ($v.Ok) { '正常' } else { '缺失' }
        $ver = if ($v.Version) { $v.Version } else { '-' }
        $path = if ($v.Path) { $v.Path } else { '-' }
        Write-Row "| $k | $st | $ver | $path |"
    }
    Write-Row ''
    $missingTools = @($dev.Keys | Where-Object { -not $dev[$_].Ok })
    if ($missingTools.Count -gt 0) {
        Write-Row "@@NOTE 未在 PATH 中找到: $($missingTools -join ', ')（可能只是没加进 PATH）"
        Write-Row ''
    }

    # ---------------- 开发环境 · 运行时细节 ----------------
    Write-Row '@@T 开发环境 · 运行时状态'
    try {
        $ns = Get-Command node -ErrorAction SilentlyContinue
        if ($ns) {
            $v = Invoke-ADNative -FilePath 'node' -Arguments @('-p', 'process.versions.v8+" | "+process.arch') -TimeoutMs 5000
            if ($v.Ok) { Write-Row "Node 内核 = $($v.Out.Trim())" }
            $mods = Invoke-ADNative -FilePath 'npm' -Arguments @('-g', 'ls', '--depth=0', '--json') -TimeoutMs 20000
            if ($mods.Ok -and $mods.Out.Trim().StartsWith('{')) {
                try {
                    $j = $mods.Out | ConvertFrom-Json
                    $deps = @($j.dependencies.PSObject.Properties)
                    Write-Row "全局 npm 包数 = $($deps.Count)"
                    if ($deps.Count -gt 0) {
                        $names = ($deps | ForEach-Object { $_.Name }) -join ', '
                        Write-Row "全局包 = $names"
                    }
                } catch { }
            }
        }
        # Python
        $py = Get-Command python -ErrorAction SilentlyContinue
        if ($py) {
            $pl = Invoke-ADNative -FilePath 'python' -Arguments @('-m', 'pip', 'list', '--format=freeze') -TimeoutMs 20000
            if ($pl.Ok) {
                $cnt = @($pl.Out -split "`r?`n" | Where-Object { $_.Trim() }).Count
                Write-Row "pip 包数 = $cnt"
            }
            $pv = Invoke-ADNative -FilePath 'python' -Arguments @('-c', 'import sys; print(sys.executable)') -TimeoutMs 5000
            if ($pv.Ok) { Write-Row "Python 解释器 = $($pv.Out.Trim())" }
        }
        # Docker
        $dk = Get-Command docker -ErrorAction SilentlyContinue
        if ($dk) {
            $di = Invoke-ADNative -FilePath 'docker' -Arguments @('info', '--format', '{{.ServerVersion}}|{{.NCPU}}|{{.MemTotal}}') -TimeoutMs 15000
            if ($di.Ok -and $di.Out.Trim()) {
                $p = $di.Out.Trim().Split('|')
                Write-Row "Docker 引擎 = 运行中, 版本 $($p[0]), 分配 $($p[1]) 核 / $(Convert-ADToGb ([double]$p[2])) GB"
                $dl = Invoke-ADNative -FilePath 'docker' -Arguments @('ps', '-a', '--format', '{{.Names}}|{{.State}}|{{.Image}}') -TimeoutMs 15000
                if ($dl.Ok) {
                    $lines = @($dl.Out -split "`r?`n" | Where-Object { $_.Trim() })
                    Write-Row "容器数 = $($lines.Count)"
                }
            } else {
                Write-Row "Docker 引擎 = 未运行/未就绪"
            }
        }
        # WSL 发行版
        $wsl = Get-Command wsl -ErrorAction SilentlyContinue
        if ($wsl) {
            $wl = Invoke-ADNative -FilePath 'wsl' -Arguments @('--list', '--verbose') -TimeoutMs 12000
            if ($wl.Ok) {
                $txt = ($wl.Out -replace "`0", '').Trim()
                if ($txt) {
                    Write-Row "WSL 发行版："
                    foreach ($l in ($txt -split "`r?`n")) {
                        $clean = $l.Trim()
                        if ($clean) { Write-Row "  $clean" }
                    }
                }
            } else {
                Write-Row "WSL = 已安装但未配置发行版或调用失败"
            }
        }
    } catch {
        Write-Row "（运行时细节读取失败: $($_.Exception.Message)）"
    }
    Write-Row ''

    # ---------------- 环境变量 ----------------
    Write-Row '@@T 环境变量 (关键项)'
    $envKeys = @('PATH','JAVA_HOME','PYTHONPATH','PYTHONHOME','NODE_PATH','NVM_HOME','NVM_SYMLINK',
        'CARGO_HOME','GOPATH','GOROOT','M2_HOME','MAVEN_HOME','GRADLE_HOME','DOTNET_ROOT',
        'CONDA_PREFIX','CUDA_PATH','VULKAN_SDK','ADB_HOME','ANDROID_HOME','SCOOP','CHOCOLATEYINSTALL',
        'TEMP','TMP','USERPROFILE','APPDATA','LOCALAPPDATA','DSH_HOME')
    Write-Row '@@TBL 变量 | 值'
    foreach ($k in $envKeys) {
        $v = [System.Environment]::GetEnvironmentVariable($k, 'Machine')
        $u = [System.Environment]::GetEnvironmentVariable($k, 'User')
        $p = [System.Environment]::GetEnvironmentVariable($k, 'Process')
        $val = if ($p) { $p } elseif ($v) { $v } elseif ($u) { $u } else { $null }
        if ($val) {
            if ($k -eq 'PATH') {
                $paths = $val -split ';' | Where-Object { $_.Trim() }
                Write-Row "| PATH（#路径数） | 机器 $([math]::Max(0,(($v -split ';') | Where-Object{$_.Trim()}).Count)) 项 / 用户 $([math]::Max(0,(($u -split ';') | Where-Object{$_.Trim()}).Count)) 项 |"
                # 无效路径
                $bad = $paths | Where-Object { -not (Test-Path -LiteralPath $_) }
                if ($bad) {
                    Write-Row "| PATH 无效项($($bad.Count)) | $((($bad | Select-Object -First 6) -join '  ;  ')) |"
                }
            } else {
                Write-Row "| $k | $val |"
            }
        }
    }
    Write-Row ''
    # PATH 过长 / 重复
    try {
        $all = ([System.Environment]::GetEnvironmentVariable('PATH','Machine') + ';' + [System.Environment]::GetEnvironmentVariable('PATH','User'))
        $items = $all -split ';' | Where-Object { $_.Trim() }
        $dup = $items | Group-Object { $_.TrimEnd('\').ToLower() } | Where-Object { $_.Count -gt 1 }
        if ($dup) {
            Write-Row "@@WARN PATH 中有 $($dup.Count) 个重复目录，可能拖慢命令查找"
            Write-Row ''
        }
        if ($all.Length -gt 2000) {
            Write-Row "@@WARN PATH 总长度 $($all.Length) 字符，接近系统上限(8192)，新装工具可能覆盖失败"
            Write-Row ''
        }
    } catch { }

    # ---------------- 软件清单 ----------------
    Write-Row '@@T 关键软件存在性'
    # 先用全盘索引兜底(PATH 里找不到的, 可能就是装在别的盘)
    try {
        if (Get-Command Build-ADExeIndex -ErrorAction SilentlyContinue) {
            $null = Build-ADExeIndex
        }
    } catch { }
    $soft = Get-ADSoftwarePresence -SoftwareRules $Cfg.SoftwareRules
    Write-Row '@@TBL 软件 | 状态 | 版本 | 路径'
    foreach ($s in $soft) {
        $st = if ($s.Ok) { '正常' } else { '缺失' }
        Write-Row "| $($s.Name) | $st | $(if ($s.Version) { $s.Version } else { '-' }) | $(if ($s.Found) { $s.Found } else { '-' }) |"
    }
    Write-Row ''
    $missStrict = @($soft | Where-Object { -not $_.Ok -and $_.Mode -eq 'Strict' })
    foreach ($m in $missStrict) { Write-Row "@@WARN 必要软件缺失: $($m.Name)" }
    if ($missStrict.Count -gt 0) { Write-Row '' }
    $global:ADFacts['SoftPresence'] = @{}
    foreach ($s in $soft) { $global:ADFacts['SoftPresence'][$s.Name] = $s.Ok }

    # ---------------- 办公环境 ----------------
    Write-Row '@@T 办公环境'
    # 打印服务
    $spool = Get-Service -Name Spooler -ErrorAction SilentlyContinue
    Write-Row "打印后台服务 = $(if ($spool) { $spool.Status } else { '未找到' })"
    try {
        $prs = Get-Printer -ErrorAction SilentlyContinue
        $cnt = if ($prs) { @($prs).Count } else { 0 }
        Write-Row "打印机数量 = $cnt"
        if ($cnt -gt 0) {
            Write-Row '@@TBL 打印机 | 状态 | 驱动'
            foreach ($p in $prs) { Write-Row "| $($p.Name) | $($p.PrinterStatus) | $($p.DriverName) |" }
            Write-Row ''
        }
    } catch {
        Write-Row "打印机查询 = 失败 ($($_.Exception.Message))"
    }
    # 字体数量
    try {
        $fonts = (Get-ChildItem "$env:SystemRoot\Fonts" -Filter '*.ttf' -ErrorAction SilentlyContinue).Count
        Write-Row "已安装字体(ttf) = $fonts"
        $global:ADFacts['FontCount'] = $fonts
    } catch { }
    # 输入法
    try {
        $ims = Get-WinUserLanguageList -ErrorAction SilentlyContinue
        if ($ims) {
            $langs = ($ims | ForEach-Object { $_.LanguageTag }) -join ', '
            Write-Row "已装语言/输入法 = $langs"
        }
    } catch { }
    # 剪贴板/可写性
    try {
        $tmpFile = Join-Path $env:TEMP ("adwrite_{0}.tmp" -f [guid]::NewGuid().ToString('N').Substring(0, 6))
        [System.IO.File]::WriteAllText($tmpFile, 'ok')
        $w = Test-Path $tmpFile
        Remove-Item $tmpFile -Force -ErrorAction SilentlyContinue
        Write-Row "临时目录可写 = $(if ($w) { '是' } else { '否' })"
    } catch { Write-Row '临时目录可写 = 否' }

    # 输入输出设备
    try {
        $audio = Get-CimInstance Win32_SoundDevice -ErrorAction SilentlyContinue
        if ($audio) { Write-Row "音频设备 = $(($audio | ForEach-Object { $_.Name }) -join ', ')" }
        $cam = Get-CimInstance Win32_PnPEntity -ErrorAction SilentlyContinue | Where-Object { $_.PNPClass -eq 'Camera' -or $_.PNPClass -eq 'Image' }
        Write-Row "摄像头/图像设备 = $(if ($cam) { @($cam).Count } else { 0 }) 个"
        $kbd = Get-CimInstance Win32_Keyboard -ErrorAction SilentlyContinue
        $mouse = Get-CimInstance Win32_PointingDevice -ErrorAction SilentlyContinue
        Write-Row "键盘 = $(if ($kbd) { @($kbd).Count } else { 0 }) 个   鼠标/指针 = $(if ($mouse) { @($mouse).Count } else { 0 }) 个"
    } catch { }
    Write-Row ''

    # ---------------- 评分 ----------------
    Write-Row '@@T 环境胜任度评分'
    Write-Row '@@NOTE 评分按需逐项对比：低于阈值的项数越多，分数越低。分数只是参考，不是绝对结论。'

    $f = $global:ADFacts
    $metrics = @{}
    $metrics['内存(GB)'] = if ($f['MemTotalGb']) { [double]$f['MemTotalGb'] } else { 0 }
    $metrics['可用磁盘(GB)'] = if ($f['SysFreeGb']) { [double]$f['SysFreeGb'] } else { 0 }
    $metrics['逻辑核心'] = if ($f['LogicalCores']) { [double]$f['LogicalCores'] } else { 0 }
    $metrics['磁盘顺序读(MB/s)'] = if ($f['DiskSeqReadMBps']) { [double]$f['DiskSeqReadMBps'] } else { 0 }
    $metrics['磁盘随机4K读(MB/s)'] = if ($f['DiskRand4KIops']) { [double]$f['DiskRand4KIops'] / 1024 * 4 } else { 0 }
    $metrics['GPU 独立显存(MB)'] = if ($f['GpuVramMb']) { [double]$f['GpuVramMb'] } else { 0 }
    $metrics['SHA256吞吐(MB/s)'] = if ($f['HashMBps']) { [double]$f['HashMBps'] } else { 0 }
    $presence = @{}
    if ($f['SoftPresence']) { $presence = $f['SoftPresence'] }
    if ($dev.Contains('Docker')) { $presence['Docker Desktop'] = $dev['Docker'].Ok }
    if ($dev.Contains('Git')) { $presence['Git'] = $dev['Git'].Ok }
    if ($dev.Contains('Python')) { $presence['Python'] = $dev['Python'].Ok }
    if ($dev.Contains('Node')) { $presence['Node.js / pnpm'] = $dev['Node'].Ok }

    # 依赖其它模块的指标
    $ext = @{}
    if ($global:ADFacts['NetNodeLatency']) { $ext['游戏网络延迟(ms)'] = $global:ADFacts['NetNodeLatency'] }
    if ($global:ADFacts['NetLossPct']) { $ext['丢包率(%)'] = $global:ADFacts['NetLossPct'] }
    if ($global:ADFacts['DiskIsSSD'] -ne $null) { $ext['SSD 系统盘'] = [bool]$global:ADFacts['DiskIsSSD'] }
    if ($global:ADFacts['VirtEnabled'] -ne $null) { $ext['虚拟化可用(VT-x/AMD-V)'] = [bool]$global:ADFacts['VirtEnabled'] }
    if ($global:ADFacts['NetOk'] -ne $null) { $ext['网络可达'] = [bool]$global:ADFacts['NetOk'] }
    if ($global:ADFacts['GpuOk'] -ne $null) { $ext['GPU 可用驱动'] = [bool]$global:ADFacts['GpuOk'] }
    if ($global:ADFacts['GpuDriverOk'] -ne $null) { $ext['GPU 驱动版本健康'] = [bool]$global:ADFacts['GpuDriverOk'] }
    if ($f['FontCount']) { $ext['字体/输入法可用'] = ($f['FontCount'] -gt 50) }
    if ($global:ADFacts['DirectXOk'] -ne $null) { $ext['DirectX 组件'] = [bool]$global:ADFacts['DirectXOk'] }
    if ($global:ADFacts['PrinterOk'] -ne $null) { $ext['打印机/打印服务'] = [bool]$global:ADFacts['PrinterOk'] }
    if ($global:ADFacts['RdpOk'] -ne $null) { $ext['远程桌面可用'] = [bool]$global:ADFacts['RdpOk'] }

    $summaryRows = @()
    $verdicts = [ordered]@{}
    foreach ($prof in $Cfg.Profiles) {
        Write-Row "@@T 档案：$($prof.Name)"
        $total = 0; $got = 0.0
        Write-Row '@@TBL 需求项 | 实测 | 要求 | 判定'
        foreach ($need in $prof.Needs) {
            $item = [string]$need.Item
            $total++
            $val = $null
            $display = '未知'
            if ($metrics.ContainsKey($item)) { $val = $metrics[$item]; $display = [string][math]::Round($val, 1) }
            elseif ($presence.ContainsKey($item)) { $val = [bool]$presence[$item]; $display = if ($val) { '有' } else { '无' } }
            elseif ($ext.ContainsKey($item)) { $val = $ext[$item]; $display = if ($val -is [bool]) { if ($val) { '有' } else { '无' } } else { "$([math]::Round([double]$val,1))" } }
            else { $display = '未取得数据' }

            $pass = $false
            $note = ''
            if ($null -eq $val) {
                $pass = $false; $note = '缺数据'
            } elseif ($need.Kind -eq 'present') {
                $pass = [bool]$val; $note = if ($pass) { '满足' } else { '不满足' }
            } elseif ($need.Kind -eq 'min') {
                $pass = ([double]$val -ge [double]$need.Want); $note = if ($pass) { '满足' } else { "需 ≥ $($need.Want)" }
            } elseif ($need.Kind -eq 'max') {
                $pass = ([double]$val -le [double]$need.Want); $note = if ($pass) { '满足' } else { "需 ≤ $($need.Want)" }
            }
            if ($pass) { $got += 1 }
            $reqText = if ($need.Kind -eq 'present') { '存在' } elseif ($need.Kind -eq 'min') { "≥ $($need.Want)" } else { "≤ $($need.Want)" }
            $fmt = Get-ADProp $need 'Fmt' ''
            Write-Row "| $item | $(if ($fmt -and $display -match '^\d') { "$display $fmt" } else { $display }) | $reqText | $note |"
        }
        $pct = if ($total -gt 0) { [math]::Round($got / $total * 100, 1) } else { 0 }
        Write-Row ''
        Write-Row "得分 = $pct %   ($got / $total 项满足)   评价 = $(Get-ADScoreColor $pct)"
        Write-Row ''
        $verdicts[$prof.Name] = $pct
        $summaryRows += "| $($prof.Name) | $($got)/$total | $pct % | $(Get-ADScoreColor $pct) |"
        if ($pct -lt 60) {
            Write-Row "@@WARN $($prof.Name) 得分仅 $pct %，不满足要求"
            Write-Row ''
        }
    }

    Write-Row '@@T 环境总分一览'
    Write-Row '@@TBL 环境 | 满足项 | 得分 | 结论'
    foreach ($r in $summaryRows) { Write-Row $r }
    Write-Row ''
    $global:ADFacts['EnvScores'] = $verdicts
}
