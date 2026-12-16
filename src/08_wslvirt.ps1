# ============================================================
#  模块 08 —— WSL / 虚拟化 / Docker / 容器
# ============================================================

function Invoke-ADModule-WslVirt {
    param($Cfg)

    # ---------------- 虚拟化能力 ----------------
    Write-Row '@@T 虚拟化能力'
    try {
        $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue
        $cpu = Get-CimInstance Win32_Processor -ErrorAction SilentlyContinue
        if ($cs) {
            $hypervisorPresent = $cs.HypervisorPresent
            Write-Row "Hypervisor 已加载 = $hypervisorPresent"
            Write-Row "（True 表示已在 Hyper-V 层运行，WSL2/vbs 可用）"
        }
        if ($cpu) {
            Write-Row "固件虚拟化(VT-x/AMD-V) = $($cpu[0].VirtualizationFirmwareEnabled)"
            Write-Row "VMM 扩展 = $($cpu[0].VMMonitorModeExtensions)"
            Write-Row "SLAT(二级地址转换) = $($cpu[0].SecondLevelAddressTranslationExtensions)"
            $global:ADFacts['VirtEnabled'] = [bool]$cpu[0].VirtualizationFirmwareEnabled
        }
        Write-Row ''
        if ($cpu -and -not $cpu[0].VirtualizationFirmwareEnabled) {
            Write-Row '@@WARN BIOS 中未开启虚拟化，WSL2 / Docker Desktop / 安卓模拟器都无法使用'
            Write-Row ''
        }
    } catch { }

    # ---------------- Windows 可选功能 ----------------
    Write-Row '@@T Windows 可选功能状态'
    $features = @('Microsoft-Windows-Subsystem-Linux','VirtualMachinePlatform','Microsoft-Hyper-V-All','Containers','Microsoft-Hyper-V-Hypervisor','HypervisorPlatform')
    Write-Row '@@TBL 功能 | 状态 | 说明'
    foreach ($f in $features) {
        try {
            $st = Get-WindowsOptionalFeature -Online -FeatureName $f -ErrorAction Stop
            $stText = switch ($st.State) { 'Enabled' { '已启用' } 'Disabled' { '未启用' } default { "$($st.State)" } }
            Write-Row "| $f | $stText | |"
        } catch {
            Write-Row "| $f | 读取失败 | |"
        }
    }
    Write-Row ''

    # ---------------- bcdedit 虚拟化相关 ----------------
    try {
        $bcd = & bcdedit /enum '{current}' 2>&1 | Out-String
        if ($bcd -match '(?im)^\s*hypervisorlaunchtype\s+(.+)$') { Write-Row "Hypervisor 启动类型 = $($Matches[1].Trim())" }
    } catch { }
    Write-Row ''

    # ---------------- WSL ----------------
    Write-Row '@@T WSL 状态'
    try {
        $wslExe = 'C:\Windows\System32\wsl.exe'
        if (Test-Path -LiteralPath $wslExe) {
            $ver = Invoke-ADNative -FilePath $wslExe -Arguments @('--version') -TimeoutMs 8000
            if ($ver.Ok) {
                $vtxt = ($ver.Out -replace "`0", '').Trim()
                foreach ($l in ($vtxt -split "`r?`n")) { if ($l.Trim()) { Write-Row ("  " + $l.Trim()) } }
                Write-Row ''
            } else {
                Write-Row '（wsl --version 调用失败，可能只装了旧版 WSL1）'
                Write-Row ''
            }
            $status = Invoke-ADNative -FilePath $wslExe -Arguments @('--status') -TimeoutMs 10000
            if ($status.Ok) {
                $stxt = ($status.Out -replace "`0", '').Trim()
                if ($stxt) {
                    Write-Row '@@T WSL 全局配置'
                    foreach ($l in ($stxt -split "`r?`n")) { if ($l.Trim()) { Write-Row ("  " + $l.Trim()) } }
                    Write-Row ''
                }
            } else {
                Write-Row '@@NOTE wsl --status 返回非 0：WSL 可能未启用虚拟化功能或需要运行 wsl --install'
                Write-Row ''
            }
            $lst = Invoke-ADNative -FilePath $wslExe -Arguments @('--list', '--verbose') -TimeoutMs 12000
            if ($lst.Ok) {
                $txt = ($lst.Out -replace "`0", '').Trim()
                $distLines = @($txt -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -and $_.Length -ge 2 })
                if ($distLines.Count -gt 0) {
                    Write-Row '@@T 已安装发行版'
                    Write-Row '@@TBL 发行版信息'
                    foreach ($l in $distLines) {
                        Write-Row "| $($l.TrimStart('*').Trim()) |"
                    }
                    Write-Row ''
                } else {
                    Write-Row '（没有已安装的发行版）'
                    Write-Row ''
                }
            }
            # 检查每个发行版是否可启动
            $dists = @()
            $dl = Invoke-ADNative -FilePath $wslExe -Arguments @('--list', '--quiet') -TimeoutMs 10000
            if ($dl.Ok) {
                $clean = ($dl.Out -replace "`0", '')
                $dists = @(
                    $clean -split "`r?`n" |
                    ForEach-Object { $_.Trim().Trim([char]0xFEFF).Trim() } |
                    Where-Object { $_ -and ($_.Length -ge 2) }
                )
            }
            if ($dists.Count -gt 0) {
                Write-Row '@@T 发行版可用性测试'
                Write-Row '@@TBL 发行版 | 测试结果 | 耗时 | 内核'
                foreach ($d in $dists) {
                    $r = Invoke-ADNative -FilePath $wslExe -Arguments @('-d', $d, '--', 'sh', '-c', 'uname -r; nproc; df -h / | tail -1') -TimeoutMs 25000
                    if ($r.Ok -and $r.Out.Trim()) {
                        $parts = $r.Out -split "`r?`n"
                        $kernel = $parts[0].Trim()
                        Write-Row "| $d | 正常 | $($r.Ms) ms | $kernel |"
                    } else {
                        Write-Row "| $d | 启动失败 | $($r.Ms) ms | $($r.Err.Trim()) |"
                        Write-Row "@@WARN WSL 发行版 $d 启动失败"
                        Write-Row ''
                    }
                }
                Write-Row ''
            }
        }
    } catch {
        Write-Row "（WSL 检测失败: $($_.Exception.Message)）"
        Write-Row ''
    }

    # ---------------- Hyper-V 虚拟机 ----------------
    Write-Row '@@T Hyper-V 虚拟机'
    try {
        if (Get-Command Get-VM -ErrorAction SilentlyContinue) {
            $vms = Get-VM -ErrorAction SilentlyContinue
            if ($vms) {
                Write-Row '@@TBL 名称 | 状态 | 处理器 | 内存(启动/动态) | 版本 | 运行时长'
                foreach ($v in $vms) {
                    $mem = "$(Convert-ADToGb $v.MemoryStartup) GB / $(Convert-ADToGb $v.MemoryAssigned) GB"
                    Write-Row "| $($v.Name) | $($v.State) | $($v.ProcessorCount) | $mem | $($v.Version) | $($v.Uptime) |"
                }
                Write-Row ''
            } else {
                Write-Row '（无 Hyper-V 虚拟机）'
                Write-Row ''
            }
        } else {
            Write-Row '（Hyper-V PowerShell 模块不可用，可能未启用 Hyper-V）'
            Write-Row ''
        }
    } catch {
        Write-Row "（Hyper-V 查询失败: $($_.Exception.Message)）"
        Write-Row ''
    }

    # ---------------- VirtualBox ----------------
    Write-Row '@@T VirtualBox'
    $vbox = $null
    foreach ($p in @('VBoxManage','C:\Program Files\Oracle\VirtualBox\VBoxManage.exe','$env:ProgramFiles\Oracle\VirtualBox\VBoxManage.exe')) {
        $pp = Resolve-ADPath $p
        if ($pp -and (Test-Path -LiteralPath $pp)) { $vbox = $pp; break }
        $c = Get-Command $pp -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($c) { $vbox = $c.Source; break }
    }
    if ($vbox) {
        Write-Row "可执行文件 = $vbox"
        $v = Invoke-ADNative -FilePath $vbox -Arguments @('--version') -TimeoutMs 8000
        if ($v.Ok) { Write-Row "版本 = $($v.Out.Trim())" }
        $vl = Invoke-ADNative -FilePath $vbox -Arguments @('list','vms') -TimeoutMs 12000
        if ($vl.Ok) {
            $lines = @($vl.Out -split "`r?`n" | Where-Object { $_.Trim() })
            Write-Row "虚拟机数量 = $($lines.Count)"
            if ($lines.Count -gt 0) {
                Write-Row '@@TBL 虚拟机 | 状态'
                foreach ($l in $lines) {
                    $n = $l -replace '^"|".*$',''
                    $st = if ($l -match 'running') { '运行中' } else { '已停止' }
                    Write-Row "| $n | $st |"
                }
                Write-Row ''
            } else {
                Write-Row ''
            }
        }
        # 扩展包
        $ext = Invoke-ADNative -FilePath $vbox -Arguments @('list','extpacks') -TimeoutMs 8000
        if ($ext.Ok -and $ext.Out -match 'Pack no. 0') { Write-Row '扩展包 = 已安装' } else { Write-Row '扩展包 = 未安装' }
        Write-Row ''
    } else {
        Write-Row '未安装或未加入 PATH'
        Write-Row ''
    }

    # ---------------- Docker ----------------
    Write-Row '@@T Docker'
    $dk = Get-Command docker -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($dk) {
        Write-Row "客户端 = $($dk.Source)"
        $cv = Invoke-ADNative -FilePath $dk.Source -Arguments @('--version') -TimeoutMs 10000
        if ($cv.Ok) { Write-Row "版本 = $($cv.Out.Trim())" }
        $info = Invoke-ADNative -FilePath $dk.Source -Arguments @('info','--format','{{json .}}') -TimeoutMs 25000
        if ($info.Ok -and $info.Out.Trim().StartsWith('{')) {
            try {
                $j = $info.Out | ConvertFrom-Json
                Write-Row "服务端版本 = $($j.ServerVersion)"
                Write-Row "操作系统/内核 = $($j.OperatingSystem) / $($j.KernelVersion)"
                Write-Row "CPU 分配 = $($j.NCPU) 核   内存 = $(Convert-ADToGb ([double]$j.MemTotal)) GB"
                Write-Row "存储驱动 = $($j.Driver)   根目录 = $($j.DockerRootDir)"
                Write-Row "容器 = $($j.Containers) (运行 $($j.ContainersRunning))   镜像 = $($j.Images)"
                Write-Row "Cgroup = $($j.CgroupDriver)   WSL 后端 = $(if ($j.OperatingSystem -match 'Docker Desktop') { '是(WSL2)' } else { '未知' })"
                $global:ADFacts['DockerOk'] = $true
            } catch { }
        } else {
            Write-Row '@@BAD Docker 引擎未运行（Docker Desktop 可能没启动）'
            $global:ADFacts['DockerOk'] = $false
        }
        $ps = Invoke-ADNative -FilePath $dk.Source -Arguments @('ps','-a','--format','{{.Names}}||{{.State}}||{{.Image}}||{{.Status}}') -TimeoutMs 20000
        if ($ps.Ok -and $ps.Out.Trim()) {
            Write-Row '@@T 容器列表'
            Write-Row '@@TBL 名称 | 状态 | 镜像 | 运行信息'
            foreach ($l in ($ps.Out -split "`r?`n")) {
                if (-not $l.Trim()) { continue }
                $f = $l.Split('||')
                Write-Row "| $($f[0]) | $($f[1]) | $($f[2]) | $($f[3]) |"
            }
            Write-Row ''
            $exited = @(($ps.Out -split "`r?`n") | Where-Object { $_ -match '\|\|exited' })
            if ($exited.Count -gt 0) {
                Write-Row "@@NOTE 有 $($exited.Count) 个容器处于 exited 状态"
                Write-Row ''
            }
        }
        $img = Invoke-ADNative -FilePath $dk.Source -Arguments @('images','--format','{{.Repository}}:{{.Tag}}||{{.Size}}') -TimeoutMs 20000
        if ($img.Ok -and $img.Out.Trim()) {
            $lines = @($img.Out -split "`r?`n" | Where-Object { $_.Trim() })
            Write-Row "镜像数量 = $($lines.Count)"
            Write-Row ''
        }
        $vol = $null
        try {
            $vol = Get-ChildItem "$env:APPDATA\Docker" -ErrorAction SilentlyContinue | Measure-Object
        } catch { }
    } else {
        Write-Row '未安装 Docker CLI'
        Write-Row ''
    }

    # ---------------- Docker Desktop 进程 ----------------
    Write-Row '@@T 容器相关进程'
    try {
        $dp = Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -match 'docker|vmmem|wslservice|com\.docker' }
        if ($dp) {
            Write-Row '@@TBL 进程 | PID | 内存'
            foreach ($d in $dp) { Write-Row "| $($d.ProcessName) | $($d.Id) | $(Convert-ADBytes $d.WorkingSet64 1) |" }
            Write-Row ''
            $vmmem = $dp | Where-Object { $_.ProcessName -eq 'vmmem' }
            if ($vmmem) {
                $sumVm = ($vmmem | Measure-Object WorkingSet64 -Sum).Sum
                Write-Row "WSL/VM 内存占用 = $(Convert-ADBytes $sumVm 1)"
                if ($sumVm -gt 6GB) {
                    Write-Row "@@WARN vmmem 占用超过 6 GB，可能 WSL 里跑了大服务没关"
                }
                Write-Row ''
            }
        } else {
            Write-Row '（无容器相关进程）'
            Write-Row ''
        }
    } catch { }

    # ---------------- WSL 配置 ----------------
    Write-Row '@@T .wslconfig'
    try {
        $wcfg = Join-Path $env:USERPROFILE '.wslconfig'
        if (Test-Path -LiteralPath $wcfg) {
            Write-Row "路径 = $wcfg"
            foreach ($l in (Get-Content -LiteralPath $wcfg -ErrorAction SilentlyContinue)) {
                if ($l.Trim()) { Write-Row $l.Trim() }
            }
            Write-Row ''
        } else {
            Write-Row '未配置 .wslconfig（使用默认：WSL 最多占用一半内存）'
            Write-Row ''
        }
    } catch { }

    # ---------------- 模拟器/沙箱 ----------------
    Write-Row '@@T 其他虚拟化相关软件'
    try {
        $apps = Get-CimInstance Win32_Process -ErrorAction SilentlyContinue | Where-Object {
            $_.Name -match '(?i)(vmware|vbox|qemu|genymotion|bluestacks|ldplayer|nox|MuMu|memu|wsa|sandboxie)'
        }
        if ($apps) {
            Write-Row '@@TBL 进程 | PID'
            foreach ($a in $apps) { Write-Row "| $($a.Name) | $($a.ProcessId) |" }
            Write-Row ''
        } else {
            Write-Row '（未运行安卓模拟器/VMware/QEMU 等）'
            Write-Row ''
        }
        # Windows 沙盒
        try {
            $sbx = Get-WindowsOptionalFeature -Online -FeatureName Containers-DisposableClientVM -ErrorAction Stop
            Write-Row "Windows 沙盒功能 = $($sbx.State)"
        } catch { }
        Write-Row ''
    } catch { }
}
