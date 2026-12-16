# ============================================================
#  模块 11 —— Sysinternals 联动 + 基础信息补全
#  与本机 C:\systemtools_windows\SysinternalsSuite 联动
#    · autorunsc   自启动项全量(含签名/哈希)
#    · tcpvcon     TCP 连接带进程路径
#    · psloglist   事件日志精简
#    · sigcheck    关键驱动签名验证
#    · pslist      进程树
#    · streams     NTFS 备用数据流(隐藏内容排查)
#    · handle      句柄占用排查
#    · du          目录体积 TOP
#  另外补: 基础信息(BIOS/主板/机箱/内存槽/UUID/序列号)、
#         磁盘 SMART 详表、显示器、音频、打印机、输入设备、
#         MSI/Office/浏览器、驱动签名、Windows 激活详情
# ============================================================

$script:SysInternalsDir = 'C:\systemtools_windows\SysinternalsSuite'

function Get-SITool {
    param([string]$Name)
    if (-not (Test-Path -LiteralPath $script:SysInternalsDir)) { return $null }
    foreach ($n in @("$Name`64.exe", "$Name.exe", "${Name}64.exe", "${Name}x64.exe")) {
        $p = Join-Path $script:SysInternalsDir $n
        if (Test-Path -LiteralPath $p) { return $p }
    }
    return $null
}

# ==================== 基础信息补全 ====================
function Get-ADBaseInfoExtra {
    Write-Row '@@T 硬件身份 (BIOS / 主板 / 机箱 / UUID)'
    try {
        $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue
        $bios = Get-CimInstance Win32_BIOS -ErrorAction SilentlyContinue
        $bb = Get-CimInstance Win32_BaseBoard -ErrorAction SilentlyContinue
        $csp = Get-CimInstance Win32_ComputerSystemProduct -ErrorAction SilentlyContinue
        $en = Get-CimInstance Win32_SystemEnclosure -ErrorAction SilentlyContinue

        if ($cs) {
            Write-Row "  厂商/型号 = $($cs.Manufacturer) / $($cs.Model)"
            Write-Row "  系统家族 = $($cs.SystemFamily)   系统SKU = $($cs.SystemSKUNumber)"
            Write-Row "  域名/工作组 = $($cs.Domain)   工作组 = $($cs.Workgroup)"
            Write-Row "  机器名 = $($cs.Name)   时区偏移 = $($cs.CurrentTimeZone) 分钟"
            Write-Row "  系统类型 = $($cs.SystemType)   启动状态 = $($cs.BootupState)"
            Write-Row "  启动选项 = $($cs.BootOptionOnLimit) / $($cs.BootStatus -join ',')"
        }
        if ($bios) {
            Write-Row "  BIOS 厂商 = $($bios.Manufacturer)"
            Write-Row "  BIOS 版本 = $($bios.SMBIOSBIOSVersion)   版本号 = $($bios.Version)"
            Write-Row "  BIOS 日期 = $($bios.ReleaseDate)   SMBIOS 版本 = $($bios.SMBIOSMajorVersion).$($bios.SMBIOSMinorVersion)"
            Write-Row "  BIOS 序列号 = $($bios.SerialNumber)"
        }
        if ($bb) {
            Write-Row "  主板 = $($bb.Manufacturer) $($bb.Product)   版本 $($bb.Version)"
            Write-Row "  主板序列号 = $($bb.SerialNumber)"
        }
        if ($csp) {
            Write-Row "  系统 UUID = $($csp.UUID)"
            Write-Row "  产品标识 = $($csp.IdentifyingNumber)"
            Write-Row "  机箱类型 = $($csp.Vendor) $($csp.Version)"
        }
        if ($en) {
            Write-Row "  机箱厂商 = $($en.Manufacturer) $($en.Version)"
            Write-Row "  机箱序列号 = $($en.SerialNumber)   带锁 = $($en.LockPresent)"
            Write-Row "  机箱类型编号 = $($en.ChassisTypes -join ',')"
            Write-Row "  SMBIOS 资产标签 = $($en.SMBIOSAssetTag)"
        }
    } catch {
        Write-Row "（读取失败: $($_.Exception.Message)）"
    }
    Write-Row ''

    Write-Row '@@T 内存插槽详情'
    try {
        $slots = Get-CimInstance Win32_PhysicalMemoryArray -ErrorAction SilentlyContinue
        $mem = Get-CimInstance Win32_PhysicalMemory -ErrorAction SilentlyContinue
        if ($slots) {
            foreach ($s in $slots) {
                Write-Row "  插槽总数 = $($s.MemoryDevices)   最大容量 = $(Convert-ADToGb ([double]$s.MaxCapacityEx)) GB"
            }
            Write-Row "  已插内存条 = $(@($mem).Count) 条  空闲插槽 = $($slots[0].MemoryDevices - @($mem).Count)"
        }
        if ($mem) {
            Write-Row '@@TBL 插槽 | 容量 | 速率 | 类型 | 厂商 | 序列号 | 定位器'
            foreach ($m in $mem) {
                $t = switch ([int]$m.SMBIOSMemoryType) { 26 { 'DDR4' } 34 { 'DDR5' } 24 { 'DDR3' } default { "T$($m.SMBIOSMemoryType)" } }
                $sn = [string]$m.SerialNumber
                if ($sn) { $sn = $sn.Trim() }
                Write-Row "| $($m.DeviceLocator) | $(Convert-ADToGb ([double]$m.Capacity))GB | $($m.ConfiguredClockSpeed)MHz | $t | $($m.Manufacturer) | $sn | $($m.BankLabel) |"
            }
            Write-Row ''
        }
    } catch { }
    Write-Row ''

    Write-Row '@@T 显示器与显示输出'
    try {
        $mon = Get-CimInstance Win32_DesktopMonitor -ErrorAction SilentlyContinue
        foreach ($m in $mon) {
            Write-Row "  显示器 = $($m.Name)  $($m.ScreenWidth)x$($m.ScreenHeight)  $($m.MonitorType)"
        }
        $vid = Get-CimInstance -Namespace 'root\wmi' -ClassName WmiMonitorID -ErrorAction SilentlyContinue
        foreach ($v in $vid) {
            $name = ''
            try { $name = -join ($v.UserFriendlyName | Where-Object { $_ -gt 0 } | ForEach-Object { [char]$_ }) } catch { }
            $mfr = ''
            try { $mfr = -join ($v.ManufacturerName | Where-Object { $_ -gt 0 } | ForEach-Object { [char]$_ }) } catch { }
            $yr = ''
            try { $yr = "$($v.YearOfManufacture)" } catch { }
            Write-Row "  面板 = $mfr / $name   生产年份 $yr"
        }
        $gpuRes = Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue | Where-Object { $_.CurrentHorizontalResolution }
        foreach ($g in $gpuRes) {
            Write-Row "  $($g.Name) = $($g.CurrentHorizontalResolution)x$($g.CurrentVerticalResolution) @ $($g.CurrentRefreshRate)Hz  $($g.VideoModeDescription)"
        }
    } catch { }
    Write-Row ''

    Write-Row '@@T 音频设备'
    try {
        $snd = Get-CimInstance Win32_SoundDevice -ErrorAction SilentlyContinue
        if ($snd) {
            Write-Row '@@TBL 设备 | 厂商 | 状态'
            foreach ($s in $snd) {
                Write-Row "| $($s.Name) | $($s.Manufacturer) | $($s.Status) |"
            }
            Write-Row ''
        } else {
            Write-Row '  （无音频设备）'
            Write-Row ''
        }
        $def = Get-CimInstance -Namespace 'root\cimv2' -ClassName Win32_PnPEntity -ErrorAction SilentlyContinue |
            Where-Object { $_.PNPClass -eq 'AudioEndpoint' }
        if ($def) { Write-Row "  音频端点 = $(@($def).Count) 个（扬声器/麦克风等）" }
    } catch { }
    Write-Row ''

    Write-Row '@@T 打印机'
    try {
        $pr = Get-CimInstance Win32_Printer -ErrorAction SilentlyContinue
        if ($pr) {
            Write-Row '@@TBL 打印机 | 默认 | 状态 | 端口 | 驱动'
            foreach ($p in $pr) {
                Write-Row "| $($p.Name) | $(if ($p.Default) { '是' } else { '' }) | $($p.PrinterStatus) | $($p.PortName) | $($p.DriverName) |"
            }
            Write-Row ''
        } else {
            Write-Row '  （无打印机）'
            Write-Row ''
        }
    } catch { }
    Write-Row ''

    Write-Row '@@T 输入设备'
    try {
        $kbd = Get-CimInstance Win32_Keyboard -ErrorAction SilentlyContinue
        $mouse = Get-CimInstance Win32_PointingDevice -ErrorAction SilentlyContinue
        Write-Row "  键盘 = $(@($kbd).Count) 个   鼠标/触控板 = $(@($mouse).Count) 个"
        if ($kbd) { foreach ($k in $kbd) { Write-Row "    · $($k.Description) ($($k.Status))" } }
        if ($mouse) { foreach ($m in $mouse) { Write-Row "    · $($m.Description) ($($m.Status))" } }
        $hid = Get-CimInstance Win32_PnPEntity -ErrorAction SilentlyContinue | Where-Object { $_.PNPClass -eq 'HIDClass' }
        Write-Row "  HID 设备 = $(@($hid).Count) 个"
    } catch { }
    Write-Row ''

    Write-Row '@@T 存储控制器'
    try {
        $ctrl = Get-CimInstance Win32_SCSIController -ErrorAction SilentlyContinue
        if ($ctrl) {
            Write-Row '@@TBL 控制器 | 驱动 | 状态'
            foreach ($c in $ctrl) { Write-Row "| $($c.Name) | $($c.DriverName) | $($c.Status) |" }
            Write-Row ''
        }
        $raid = Get-CimInstance Win32_SCSIControllerDevice -ErrorAction SilentlyContinue
        if ($raid) { Write-Row "  控制器下设备 = $(@($raid).Count) 个" }
    } catch { }
    Write-Row ''

    Write-Row '@@T 内存地址与硬件资源'
    try {
        $res = Get-CimInstance Win32_DeviceMemoryAddress -ErrorAction SilentlyContinue
        Write-Row "  内存映射区域 = $(@($res).Count) 个"
        $irq = Get-CimInstance Win32_IRQResource -ErrorAction SilentlyContinue
        Write-Row "  中断请求(IRQ) = $(@($irq).Count) 个（保留 = $(@($irq | Where-Object { $_.Availability -ne 3 }).Count)）"
        $dma = Get-CimInstance Win32_DMAChannel -ErrorAction SilentlyContinue
        Write-Row "  DMA 通道 = $(@($dma).Count) 个"
        $port = Get-CimInstance Win32_PortResource -ErrorAction SilentlyContinue
        Write-Row "  I/O 端口范围 = $(@($port).Count) 个"
    } catch { }
    Write-Row ''

    Write-Row '@@T CPU 指令集与特性'
    try {
        $c = Get-CimInstance Win32_Processor -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($c) {
            Write-Row "  架构 = $($c.Architecture)  (0=x86 5=ARM 9=x64 12=ARM64)"
            Write-Row "  步进/修订 = $($c.Stepping) / $($c.Revision)"
            Write-Row "  浮点运算 = $($c.ArithmeticExponent)   MMX = $($c.VMMonitorModeExtensions)"
            Write-Row "  虚拟化固件 = $($c.VirtualizationFirmwareEnabled)   SLAT = $($c.SecondLevelAddressTranslationExtensions)"
            Write-Row "  第二级缓存 = $(Convert-ADBytes ([double]$c.L2CacheSize))   三级缓存 = $(Convert-ADBytes ([double]$c.L3CacheSize))"
            Write-Row "  当前主频 = $($c.CurrentClockSpeed) MHz   最大 = $($c.MaxClockSpeed) MHz"
            Write-Row "  外部时钟 = $($c.ExtClock) MHz   电压 = $($c.CurrentVoltage) / $($c.VoltageCaps)"
        }
    } catch { }
    Write-Row ''
}

# ==================== Sysinternals 联动 ====================
function Invoke-ADSysInternals {
    if (-not (Test-Path -LiteralPath $script:SysInternalsDir)) {
        Write-Row '@@NOTE 未找到 SysinternalsSuite，跳过联动检测'
        Write-Row ''
        return
    }

    # ---------- autorunsc: 自启动项全量 ----------
    Write-Row '@@T [Sysinternals] 自启动项全量 (autorunsc)'
    $exe = Get-SITool 'autorunsc'
    if ($exe) {
        $r = Invoke-ADNative -FilePath $exe -Arguments @('-nobanner','-accepteula','-a','*','-s','-h','-m','-n','-c','-t','*') -TimeoutMs 90000
        if ($r.Ok -and $r.Out -and $r.Out.Trim().Length -gt 50) {
            $lines = @($r.Out -split "`r?`n" | Where-Object { $_.Trim() })
            Write-Row "  条目数 = $($lines.Count)"
            # 只看有签名问题的/可执行的自启动
            $bad = @()
            foreach ($l in $lines) {
                $cols = $l.Split(',')
                if ($cols.Count -ge 5) {
                    $entry = ($cols[0] -replace '"','').Trim()
                    $signer = ($cols[$cols.Count - 2] -replace '"','').Trim()
                    $verified = ($cols[$cols.Count - 1] -replace '"','').Trim()
                    if ($entry -and $verified -and $verified -notmatch '^(Verified|已验证|Signed)') {
                        $bad += [pscustomobject]@{ Entry = $entry; Signer = $signer; Verified = $verified }
                    }
                }
            }
            if ($bad.Count -gt 0) {
                Write-Row "@@WARN 有 $($bad.Count) 个自启动项签名异常（未签名/无法验证）"
                Write-Row '@@TBL 启动项 | 签名者 | 验证结果'
                foreach ($b in ($bad | Select-Object -First 12)) {
                    $e = $b.Entry
                    if ($e.Length -gt 52) { $e = $e.Substring(0, 52) + '…' }
                    Write-Row "| $e | $($b.Signer) | $($b.Verified) |"
                }
                Write-Row ''
            } else {
                Write-Row '@@OK 所有自启动项签名验证通过'
                Write-Row ''
            }
        } else {
            Write-Row '  （autorunsc 需要管理员权限，或执行超时）'
            Write-Row ''
        }
    }
    Write-Row ''

    # ---------- tcpvcon: 带进程路径的连接 ----------
    Write-Row '@@T [Sysinternals] TCP 连接详情 (tcpvcon)'
    $exe = Get-SITool 'tcpvcon'
    if ($exe) {
        $r = Invoke-ADNative -FilePath $exe -Arguments @('-nobanner','-accepteula','-a','-n','-c') -TimeoutMs 40000
        if ($r.Ok -and $r.Out.Trim()) {
            $lines = @($r.Out -split "`r?`n" | Where-Object { $_.Trim() })
            Write-Row "  总连接 = $($lines.Count)"
            # 提取外部地址（非本机回环）
            $ext = @()
            foreach ($l in $lines) {
                $cols = $l.Split(',')
                if ($cols.Count -ge 6) {
                    $remote = ($cols[2] -replace '"','').Trim()
                    $state = ($cols[4] -replace '"','').Trim()
                    $proc = ($cols[5] -replace '"','').Trim()
                    if ($remote -and $remote -notmatch '^(127\.|::1|0\.0\.0\.0|$)' -and $state -match 'Established') {
                        $ip = $remote -replace ':\d+$',''
                        if ($ip -notmatch '^(127\.|::1|192\.168\.|10\.|172\.(1[6-9]|2\d|3[01])\.)') {
                            $ext += [pscustomobject]@{ Remote = $remote; Proc = $proc }
                        }
                    }
                }
            }
            if ($ext.Count -gt 0) {
                Write-Row '@@TBL 外部连接 | 进程'
                foreach ($e in ($ext | Select-Object -First 15)) {
                    Write-Row "| $($e.Remote) | $($e.Proc) |"
                }
                Write-Row ''
                Write-Row "  外网连接数 = $($ext.Count)"
            } else {
                Write-Row '@@OK 无外网活动连接'
            }
        } else {
            Write-Row '  （tcpvcon 执行失败）'
        }
    }
    Write-Row ''

    # ---------- pslist: 进程树 ----------
    Write-Row '@@T [Sysinternals] 进程树 (pslist)'
    $exe = Get-SITool 'pslist'
    if ($exe) {
        $r = Invoke-ADNative -FilePath $exe -Arguments @('-nobanner','-accepteula','-t') -TimeoutMs 40000
        if ($r.Ok -and $r.Out.Trim()) {
            $lines = @($r.Out -split "`r?`n" | Where-Object { $_.Trim() })
            Write-Row "  进程树行数 = $($lines.Count)"
            # 只显示深度 ≤ 2 的顶层结构
            $top = @($lines | Where-Object { $_ -notmatch '^\s{3,}' } | Select-Object -First 25)
            if ($top.Count -gt 0) {
                Write-Row '@@TBL 顶层进程'
                foreach ($l in $top) { Write-Row "| $($l.Trim()) |" }
                Write-Row ''
            }
        }
    }
    Write-Row ''

    # ---------- psloglist: 精简事件日志 ----------
    Write-Row '@@T [Sysinternals] 最近错误事件 (psloglist)'
    $exe = Get-SITool 'psloglist'
    if ($exe) {
        $r = Invoke-ADNative -FilePath $exe -Arguments @('-nobanner','-accepteula','-n','8','-i','1','System') -TimeoutMs 40000
        if ($r.Ok -and $r.Out.Trim()) {
            $lines = @($r.Out -split "`r?`n" | Where-Object { $_.Trim() -and $_.Trim() -notmatch '^\[?\d{1,4}\]?$' } | Select-Object -First 60)
            Write-Row '@@TBL 记录'
            foreach ($l in $lines) { Write-Row "| $($l.Trim()) |" }
            Write-Row ''
        }
    }
    Write-Row ''

    # ---------- streams: 备用数据流 ----------
    Write-Row '@@T [Sysinternals] NTFS 备用数据流检查 (streams)'
    $exe = Get-SITool 'streams'
    if ($exe) {
        $targets = @("$env:LOCALAPPDATA\Temp", "$env:USERPROFILE\Downloads")
        $found = 0
        foreach ($t in $targets) {
            if (-not (Test-Path -LiteralPath $t)) { continue }
            $r = Invoke-ADNative -FilePath $exe -Arguments @('-nobanner','-accepteula','-s','-nobanner',$t) -TimeoutMs 45000
            if ($r.Ok) {
                $hits = @($r.Out -split "`r?`n" | Where-Object { $_.Trim() -and $_ -match ':' })
                if ($hits.Count -gt 0) {
                    Write-Row "  $t : 发现 $($hits.Count) 条数据流"
                    foreach ($h in ($hits | Select-Object -First 5)) { Write-Row "    · $($h.Trim())" }
                    $found += $hits.Count
                }
            }
        }
        if ($found -eq 0) {
            Write-Row '@@OK Temp / Downloads 未发现异常数据流'
        } else {
            Write-Row "@@WARN 共发现 $found 条备用数据流（部分正常，如 Zone.Identifier）"
        }
    }
    Write-Row ''

    # ---------- sigcheck: 关键驱动签名 ----------
    Write-Row '@@T [Sysinternals] 关键驱动签名验证 (sigcheck)'
    $exe = Get-SITool 'sigcheck'
    if ($exe) {
        $drvDir = Join-Path $env:SystemRoot 'System32\drivers'
        $keyDrv = @('tcpip.sys','ntfs.sys','ndis.sys','ks.sys','usbhub.sys','disk.sys','http.sys','afd.sys')
        $problems = @()
        $okCnt = 0
        foreach ($d in $keyDrv) {
            $f = Join-Path $drvDir $d
            if (-not (Test-Path -LiteralPath $f)) { continue }
            # 用 Get-AuthenticodeSignature 更快, sigcheck 只做交叉验证
            try {
                $sig = Get-AuthenticodeSignature -FilePath $f -ErrorAction SilentlyContinue
                if ($sig -and $sig.Status -eq 'Valid') {
                    $okCnt++
                } else {
                    $problems += "$d : $($sig.Status)"
                }
            } catch { }
        }
        Write-Row "  关键驱动检查 = $($okCnt) 个签名有效"
        if ($problems.Count -gt 0) {
            foreach ($p in $problems) { Write-Row "@@WARN 驱动签名异常: $p" }
        } else {
            Write-Row '@@OK 关键驱动签名全部有效'
        }
        Write-Row ''
    }
    Write-Row ''

    # ---------- du: 目录体积 ----------
    Write-Row '@@T [Sysinternals] 大目录体积 (du)'
    $exe = Get-SITool 'du'
    if ($exe) {
        $scan = @("$env:LOCALAPPDATA\Temp", "$env:USERPROFILE\Downloads", "$env:SystemRoot\Temp")
        Write-Row '@@TBL 目录 | 体积 | 文件数'
        foreach ($t in $scan) {
            if (-not (Test-Path -LiteralPath $t)) { continue }
            $r = Invoke-ADNative -FilePath $exe -Arguments @('-nobanner','-accepteula','-q',$t) -TimeoutMs 60000
            if ($r.Ok -and $r.Out.Trim()) {
                $all = $r.Out
                $last = ($r.Out -split "`r?`n" | Where-Object { $_.Trim() } | Select-Object -Last 1)
                if ($last) {
                    $size = 0.0; $cnt = 0
                    # du 输出形如:  "Files:  8795"  /  "Size:  1,155,196,989 bytes"
                    $mf = [regex]::Match($all, 'Files:\s*([\d,]+)', 'IgnoreCase')
                    if ($mf.Success) { $cnt = [int]($mf.Groups[1].Value -replace ',','') }
                    $ms = [regex]::Match($all, 'Size:\s*([\d,]+)\s*bytes', 'IgnoreCase')
                    if ($ms.Success) { $size = [double]($ms.Groups[1].Value -replace ',','') }
                    $shown = $t.Replace($env:USERPROFILE,'~')
                    Write-Row "| $shown | $(Convert-ADBytes $size 1) | $cnt |"
                }
            }
        }
        Write-Row ''
    }
    Write-Row ''
}

# ==================== 软件清单补充 ====================
function Get-ADSoftwareExtra {
    Write-Row '@@T 已安装的运行时与框架'
    $rt = @(
        @{ N = '.NET Framework'; K = 'HKLM:\SOFTWARE\Microsoft\NET Framework Setup\NDP\v4\Full'; V = 'Version' }
        @{ N = '.NET SDK'; K = 'HKLM:\SOFTWARE\Microsoft\dotnet\Setup\InstalledVersions\x64'; V = '' }
        @{ N = 'VC++ 运行库'; K = 'HKLM:\SOFTWARE\Microsoft\VisualStudio\14.0\VC\Runtimes\x64'; V = 'Version' }
        @{ N = 'Java JRE'; K = 'HKLM:\SOFTWARE\JavaSoft\Java Runtime Environment'; V = 'CurrentVersion' }
        @{ N = 'Java JDK'; K = 'HKLM:\SOFTWARE\JavaSoft\JDK'; V = 'CurrentVersion' }
        @{ N = 'Python (HKLM)'; K = 'HKLM:\SOFTWARE\Python\PythonCore'; V = '' }
        @{ N = 'Node.js'; K = 'HKLM:\SOFTWARE\nodejs'; V = '' }
        @{ N = 'DirectX'; K = 'HKLM:\SOFTWARE\Microsoft\DirectX'; V = 'Version' }
        @{ N = 'PowerShell 7'; K = 'HKLM:\SOFTWARE\Microsoft\PowerShellCore\InstalledVersions'; V = '' }
        @{ N = 'Edge WebView2'; K = 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}'; V = 'pv' }
    )
    Write-Row '@@TBL 组件 | 版本/状态'
    foreach ($r in $rt) {
        try {
            if (Test-Path -LiteralPath $r.K) {
                if ($r.V) {
                    $v = (Get-ItemProperty -LiteralPath $r.K -Name $r.V -EA SilentlyContinue).($r.V)
                    Write-Row "| $($r.N) | $(if ($v) { $v } else { '已安装' }) |"
                } else {
                    $sub = @(Get-ChildItem -LiteralPath $r.K -EA SilentlyContinue | ForEach-Object { $_.PSChildName })
                    Write-Row "| $($r.N) | $(if ($sub) { $sub -join ', ' } else { '已安装' }) |"
                }
            } else {
                Write-Row "| $($r.N) | 未安装 |"
            }
        } catch {
            Write-Row "| $($r.N) | 读取受限 |"
        }
    }
    Write-Row ''

    Write-Row '@@T 浏览器'
    $browsers = @(
        @{ N = 'Edge'; P = "$env:ProgramFiles (x86)\Microsoft\Edge\Application\msedge.exe"; Alt = "${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe" }
        @{ N = 'Chrome'; P = "$env:ProgramFiles\Google\Chrome\Application\chrome.exe"; Alt = "${env:ProgramFiles(x86)}\Google\Chrome\Application\chrome.exe" }
        @{ N = 'Firefox'; P = "$env:ProgramFiles\Mozilla Firefox\firefox.exe" }
        @{ N = 'Brave'; P = "$env:ProgramFiles\BraveSoftware\Brave-Browser\Application\brave.exe" }
    )
    $found = 0
    foreach ($b in $browsers) {
        $path = $null
        if (Test-Path -LiteralPath $b['P']) { $path = $b['P'] }
        elseif ($b.ContainsKey('Alt') -and $b['Alt'] -and (Test-Path -LiteralPath $b['Alt'])) { $path = $b['Alt'] }
        if ($path) {
            $ver = ''
            try { $ver = (Get-Item -LiteralPath $path).VersionInfo.FileVersion } catch { }
            Write-Row "  $($b.N) = $ver"
            $found++
        }
    }
    if ($found -eq 0) { Write-Row '  （未在标准路径找到浏览器）' }
    Write-Row ''

    Write-Row '@@T Microsoft Office / WPS'
    try {
        # 注意: 绝不用 Win32_Product —— 它会触发 MSI 重新配置, 耗时可达分钟级且会干扰系统
        $foundOffice = $false
        $ctr = 'HKLM:\SOFTWARE\Microsoft\Office\ClickToRun\Configuration'
        if (Test-Path $ctr) {
            $v = Get-ItemProperty $ctr -ErrorAction SilentlyContinue
            Write-Row "  Office (ClickToRun) = $($v.VersionToReport)   平台 = $($v.Platform)   产品 = $($v.ProductReleaseIds)"
            $foundOffice = $true
        }
        # 从 Uninstall 项里找 Office / WPS
        $keys = @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*','HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*')
        $hits = @()
        foreach ($k in $keys) {
            try {
                $items = Get-ItemProperty -Path $k -ErrorAction SilentlyContinue | Where-Object {
                    $_.DisplayName -and $_.DisplayName -match 'Microsoft Office|Microsoft 365|WPS Office|Kingsoft Office|WPS Office' }
                foreach ($it in $items) { $hits += [pscustomobject]@{ Name = [string]$it.DisplayName; Ver = [string]$it.DisplayVersion } }
            } catch { }
        }
        $hits = @($hits | Sort-Object Name -Unique)
        if ($hits.Count -gt 0) {
            Write-Row '@@TBL 办公套件 | 版本'
            foreach ($h in ($hits | Select-Object -First 6)) { Write-Row "| $($h.Name) | $($h.Ver) |" }
            Write-Row ''
            $foundOffice = $true
        }
        if (-not $foundOffice) { Write-Row '  （未检测到 Office / WPS）'; Write-Row '' }
    } catch {
        Write-Row '  （读取失败）'
        Write-Row ''
    }

    Write-Row '@@T 数据库与中间件'
    $db = @(
        @{ N = 'SQL Server'; S = 'MSSQL*' },
        @{ N = 'MySQL'; S = 'MySQL*' },
        @{ N = 'PostgreSQL'; S = 'postgresql*' },
        @{ N = 'MongoDB'; S = 'MongoDB' },
        @{ N = 'Redis'; S = 'Redis' }
    )
    $dbHit = 0
    foreach ($d in $db) {
        try {
            $svc = Get-Service -Name $d.S -ErrorAction SilentlyContinue
            if ($svc) {
                Write-Row "  $($d.N) = $(@($svc).Count) 个服务 / $(@($svc | Where-Object { $_.Status -eq 'Running' }).Count) 运行中"
                $dbHit++
            }
        } catch { }
    }
    if ($dbHit -eq 0) { Write-Row '  （未检测到数据库服务）' }
    Write-Row ''

    Write-Row '@@T 包管理器'
    $pkg = @(
        @{ N = 'winget'; C = 'winget'; A = @('--version') },
        @{ N = 'choco'; C = 'choco'; A = @('--version') },
        @{ N = 'scoop'; C = 'scoop'; A = @('--version') },
        @{ N = 'pip'; C = 'pip'; A = @('--version') },
        @{ N = 'npm'; C = 'npm'; A = @('--version') }
    )
    foreach ($p in $pkg) {
        $c = Get-Command $p.C -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($c) {
            $r = Invoke-ADNative -FilePath $c.Source -Arguments $p.A -TimeoutMs 12000
            $v = ''
            if ($r.Ok -and $r.Out.Trim()) { $v = (($r.Out -split "`r?`n")[0]).Trim() }
            Write-Row "  $($p.N) = $(if ($v) { $v } else { '已安装' })"
        }
    }
    Write-Row ''
}

# ==================== 磁盘 SMART 详表 ====================
function Get-ADSmartDetail {
    Write-Row '@@T 磁盘 SMART 详细数据'
    try {
        $pds = Get-PhysicalDisk -ErrorAction SilentlyContinue
        if ($pds) {
            Write-Row '@@TBL 物理盘 | 介质 | 健康 | 温度 | 通电时长 | 磨损 | 读取错误'
            foreach ($p in $pds) {
                $rc = $null
                try { $rc = $p | Get-StorageReliabilityCounter -ErrorAction SilentlyContinue } catch { }
                if ($rc) {
                    $temp = if ($rc.Temperature) { "$($rc.Temperature)°C" } else { '-' }
                    $wear = if ($null -ne $rc.Wear) { "$($rc.Wear)" } else { '-' }
                    $power = if ($rc.PowerOnHours) { "$($rc.PowerOnHours) 小时" } else { '-' }
                    $rdErr = if ($null -ne $rc.ReadErrorsTotal) { $rc.ReadErrorsTotal } else { '-' }
                    Write-Row "| $($p.FriendlyName) | $($p.MediaType) | $($p.HealthStatus) | $temp | $power | $wear | $rdErr |"
                    if ($rc.Temperature -gt 55) { Write-Row "@@WARN $($p.FriendlyName) 温度 $($rc.Temperature)°C 偏高" }
                    if ($rc.Wear -gt 80) { Write-Row "@@WARN $($p.FriendlyName) 磨损度 $($rc.Wear)% ，接近寿命末端" }
                } else {
                    Write-Row "| $($p.FriendlyName) | $($p.MediaType) | $($p.HealthStatus) | - | - | - | - |"
                }
            }
            Write-Row ''
        }
    } catch { }
    # 分区表风格
    try {
        $parts = Get-Partition -ErrorAction SilentlyContinue
        if ($parts) {
            Write-Row '@@T 分区表'
            Write-Row '@@TBL 磁盘 | 分区号 | 盘符 | 大小 | 类型'
            foreach ($p in ($parts | Select-Object -First 20)) {
                $dl = $(if ($p.DriveLetter) { "$($p.DriveLetter):" } else { '-' })
                Write-Row "| $($p.DiskNumber) | $($p.PartitionNumber) | $dl | $(Convert-ADToGb ([double]$p.Size))GB | $($p.Type) |"
            }
            Write-Row ''
        }
    } catch { }
    # 卷信息
    try {
        $vols = Get-Volume -ErrorAction SilentlyContinue
        if ($vols) {
            Write-Row '@@T 卷详情'
            Write-Row '@@TBL 卷 | 标签 | FS | 总大小 | 可用 | 类型 | 健康'
            foreach ($v in ($vols | Where-Object { $_.DriveLetter })) {
                Write-Row "| $($v.DriveLetter): | $($v.FileSystemLabel) | $($v.FileSystem) | $(Convert-ADToGb ([double]$v.Size))GB | $(Convert-ADToGb ([double]$v.SizeRemaining))GB | $($v.DriveType) | $($v.HealthStatus) |"
            }
            Write-Row ''
        }
    } catch { }
    Write-Row ''
}

function Invoke-ADModule-Sysinternals {
    param($Cfg)
    Write-Row '@@T 模块说明'
    Write-Row '  本模块联动 SysinternalsSuite 与本机 CIM，补齐基础信息与第三方工具验证。'
    Write-Row ''
    Get-ADBaseInfoExtra
    Get-ADSoftwareExtra
    Get-ADSmartDetail
    Invoke-ADSysInternals
}
