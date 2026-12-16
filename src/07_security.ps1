# ============================================================
#  模块 07 —— 安全与系统完整性
# ============================================================

function Invoke-ADModule-Security {
    param($Cfg)
    $sc = @{}
    if ($Cfg.SecurityConfig) { $sc = $Cfg.SecurityConfig }

    # ---------------- Defender ----------------
    if ($sc.CheckDefender -ne $false) {
        Write-Row '@@T Microsoft Defender 状态'
        try {
            $mp = Get-MpComputerStatus -ErrorAction Stop
            Write-Row "实时保护 = $(if ($mp.RealTimeProtectionEnabled) { '已开启' } else { '已关闭' })"
            Write-Row "防病毒引擎 = $(if ($mp.AntivirusEnabled) { '启用' } else { '禁用' })"
            Write-Row "引擎版本 = $($mp.AMEngineVersion)"
            Write-Row "特征库版本 = $($mp.AntivirusSignatureVersion)"
            Write-Row "特征库日期 = $($mp.AntivirusSignatureLastUpdated)"
            Write-Row "上次快速扫描 = $($mp.QuickScanStartTime)"
            Write-Row "上次全盘扫描 = $($mp.FullScanStartTime)"
            Write-Row "篡改防护 = $(if ($mp.IsTamperProtected) { '已开启' } else { '未开启' })"
            Write-Row "云保护 = $(if ($mp.MAPSReporting) { '已加入' } else { '未加入' })"
            Write-Row ''
            if (-not $mp.RealTimeProtectionEnabled) {
                Write-Row '@@NOTE Defender 实时保护关闭属正常（装了火绒一般会接管），请确认火绒防护在运行。'
                Write-Row ''
            }
        } catch {
            Write-Row "（Defender 状态不可读: 已被第三方安全软件接管或服务关闭）"
            Write-Row ''
        }
        # 威胁历史
        try {
            $threats = Get-MpThreatDetection -ErrorAction SilentlyContinue
            if ($threats) {
                Write-Row "@@T 历史威胁记录 ($(@($threats).Count) 条)"
                Write-Row '@@TBL 时间 | 威胁ID | 资源'
                foreach ($t in ($threats | Sort-Object InitialDetectionTime -Descending | Select-Object -First 10)) {
                    Write-Row "| $($t.InitialDetectionTime) | $($t.ThreatID) | $(($t.Resources | Select-Object -First 1)) |"
                }
                Write-Row ''
            } else {
                Write-Row '@@OK 无威胁检测记录'
                Write-Row ''
            }
        } catch { }
    }

    # ---------------- 安全中心(第三方 AV 注册) ----------------
    Write-Row '@@T 已注册的安全产品'
    try {
        $avs = Get-CimInstance -Namespace 'root\SecurityCenter2' -ClassName AntiVirusProduct -ErrorAction SilentlyContinue
        if ($avs) {
            Write-Row '@@TBL 产品 | 状态码(hex) | 路径 | 判定'
            $activeCount = 0
            foreach ($a in $avs) {
                $hex = '{0:X}' -f $a.productState
                $isOn = $false
                try {
                    $val = [Convert]::ToInt32($hex, 16)
                    # 0x1000 位 = 实时防护开启
                    $isOn = ((($val -shr 12) -band 0xF) -eq 1)
                } catch { }
                if ($isOn) { $activeCount++ }
                Write-Row "| $($a.displayName) | $hex | $($a.pathToSignedProductExe) | $(if ($isOn) { '启用' } else { '未启用' }) |"
            }
            Write-Row ''
            if ($activeCount -gt 1) {
                Write-Row "@@WARN 有 $activeCount 款杀毒产品处于启用状态，同时开启可能互相拦截"
                Write-Row ''
            }
        } else {
            Write-Row '（安全中心中没有注册的产品）'
            Write-Row ''
        }
    } catch {
        Write-Row "（安全中心读取失败: $($_.Exception.Message)）"
        Write-Row ''
    }

    # ---------------- 防火墙 ----------------
    if ($sc.CheckFirewall -ne $false) {
        Write-Row '@@T 防火墙状态'
        try {
            $fw = Get-NetFirewallProfile -ErrorAction SilentlyContinue
            Write-Row '@@TBL 配置文件 | 状态 | 入站默认 | 出站默认 | 通知'
            foreach ($p in $fw) {
                Write-Row "| $($p.Name) | $($p.Enabled) | $($p.DefaultInboundAction) | $($p.DefaultOutboundAction) | $($p.NotifyOnListen) |"
            }
            Write-Row ''
            $off = @($fw | Where-Object { -not $_.Enabled })
            if ($off.Count -gt 0) {
                Write-Row "@@WARN 防火墙 $(($off | ForEach-Object { $_.Name }) -join '/') 配置处于关闭状态"
                Write-Row ''
            }
        } catch { }
    }

    # ---------------- Defender 排除项 ----------------
    Write-Row '@@T 杀毒排除项'
    try {
        $pref = Get-MpPreference -ErrorAction SilentlyContinue
        if ($pref) {
            $paths = @($pref.ExclusionPath | Where-Object { $_ })
            $exts  = @($pref.ExclusionExtension | Where-Object { $_ })
            $procs = @($pref.ExclusionProcess | Where-Object { $_ })
            Write-Row "排除路径 = $(if ($paths) { $paths.Count } else { 0 })  项"
            if ($paths.Count -gt 0) { Write-Row "  $($paths -join ' ; ')" }
            Write-Row "排除扩展 = $(if ($exts) { $exts -join ', ' } else { '无' })"
            Write-Row "排除进程 = $(if ($procs) { $procs -join ', ' } else { '无' })"
            Write-Row ''
            if ($paths.Count -gt 3) {
                Write-Row "@@NOTE 排除项较多，请确认都是你自己加的。"
                Write-Row ''
            }
        }
    } catch { }

    # ---------------- Device Guard / VBS ----------------
    Write-Row '@@T 内核防护 (HVCI / VBS)'
    try {
        $dg = Get-CimInstance -Namespace 'root\Microsoft\Windows\DeviceGuard' -ClassName Win32_DeviceGuard -ErrorAction SilentlyContinue
        if ($dg) {
            Write-Row "VBS 状态 = $($dg.VirtualizationBasedSecurityStatus) (0=关 1=已配置未运行 2=运行中)"
            Write-Row "安全服务运行 = $($dg.SecurityServicesRunning -join ', ') (1=CredGuard 2=HVCI 3=SystemGuard 4=SMM)"
            Write-Row "可用安全属性 = $($dg.AvailableSecurityProperties -join ', ')"
            Write-Row "代码完整性策略 = $($dg.CodeIntegrityPolicyEnforcementStatus)"
            $global:ADFacts['VbsStatus'] = $dg.VirtualizationBasedSecurityStatus
        }
    } catch { }

    # ---------------- Core Isolation ----------------
    try {
        $ci = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity' -ErrorAction SilentlyContinue
        if ($ci) { Write-Row "内存完整性(HVCI) = $(if ($ci.Enabled -eq 1) { '已开启' } else { '未开启' })" }
        $ci2 = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard' -ErrorAction SilentlyContinue
        if ($ci2) { Write-Row "DeviceGuard 已启用虚拟化 = $($ci2.EnableVirtualizationBasedSecurity)" }
        Write-Row ''
    } catch { }

    # ---------------- Secure Boot / TPM ----------------
    if ($sc.CheckSecureBoot -ne $false) {
        Write-Row '@@T 安全启动 / TPM'
        try {
            $sb = Confirm-SecureBootUEFI -ErrorAction Stop
            Write-Row "安全启动 = $(if ($sb) { '已开启' } else { '未开启' })"
        } catch {
            Write-Row "安全启动 = 不可用（可能是 BIOS/Legacy 模式或缺少权限）"
        }
        try {
            $tpm = Get-Tpm -ErrorAction Stop
            Write-Row "TPM 存在 = $($tpm.TpmPresent)   就绪 = $($tpm.TpmReady)   已启用 = $($tpm.TpmEnabled)"
            if ($tpm.TpmPresent) {
                try {
                    $t = Get-TpmEndorsementKeyInfo -ErrorAction SilentlyContinue
                } catch { }
            }
            $global:ADFacts['TpmPresent'] = [bool]$tpm.TpmPresent
        } catch {
            Write-Row 'TPM = 读取失败（可能需要管理员或设备无 TPM）'
        }
        Write-Row ''
    }

    # ---------------- BitLocker ----------------
    if ($sc.CheckBitLocker -ne $false) {
        Write-Row '@@T 磁盘加密 (BitLocker)'
        try {
            $bl = Get-BitLockerVolume -ErrorAction SilentlyContinue
            if ($bl) {
                Write-Row '@@TBL 卷 | 保护状态 | 加密百分比 | 加密方式 | 密钥保护器'
                foreach ($v in $bl) {
                    $kp = ($v.KeyProtector | ForEach-Object { $_.KeyProtectorType }) -join ', '
                    Write-Row "| $($v.MountPoint) | $($v.ProtectionStatus) | $($v.EncryptionPercentage) | $($v.EncryptionMethod) | $kp |"
                }
                Write-Row ''
                if ($bl | Where-Object { $_.VolumeStatus -eq 'FullyDecrypted' -and $_.MountPoint -eq $env:SystemDrive }) {
                    Write-Row '@@NOTE 系统盘未加密，若在意数据安全可考虑开启 BitLocker'
                    Write-Row ''
                }
            }
        } catch {
            Write-Row "（BitLocker 读取失败，可能是家庭版: $($_.Exception.Message)）"
            Write-Row ''
        }
    }

    # ---------------- 更新 ----------------
    if ($sc.CheckUpdates -ne $false) {
        Write-Row '@@T Windows 更新状态'
        try {
            $hot = Get-HotFix -ErrorAction SilentlyContinue | Sort-Object InstalledOn -Descending | Select-Object -First 8
            if ($hot) {
                Write-Row '@@TBL 补丁 | 说明 | 安装时间 | 来源'
                foreach ($h in $hot) {
                    $hfId = '-'; $hfDesc = '-'; $hfDate = '-'
                    try { if ($h.HotFixID) { $hfId = $h.HotFixID } } catch { }
                    try { if ($h.Description) { $hfDesc = $h.Description } } catch { }
                    try { if ($h.InstalledOn) { $hfDate = ([datetime]$h.InstalledOn).ToString('yyyy-MM-dd') } } catch { }
                    Write-Row "| $hfId | $hfDesc | $hfDate | Windows Update |"
                }
                Write-Row ''
                $latest = $null
                try { $latest = ($hot | Select-Object -First 1).InstalledOn } catch { $latest = $null }
                $maxDays = if ($sc.UpdateMaxDays) { [int]$sc.UpdateMaxDays } else { 35 }
                if ($latest) {
                    $days = [int]((Get-Date) - [datetime]$latest).TotalDays
                    Write-Row "距最近补丁安装 = $days 天"
                    if ($days -gt $maxDays) {
                        Write-Row "@@WARN 距上次补丁安装已 $days 天（阈值 $maxDays 天），建议检查更新"
                    }
                    Write-Row ''
                }
            }
            # 挂起的更新/重启
            $rebootPending = @()
            if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') { $rebootPending += 'Windows Update 需要重启' }
            if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') { $rebootPending += 'CBS 组件安装需要重启' }
            if (Test-Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\PendingFileRenameOperations') { $rebootPending += '存在待重命名文件操作' }
            if ($rebootPending) {
                Write-Row "@@WARN 系统存在挂起的重启：$($rebootPending -join ' / ')"
                Write-Row ''
            } else {
                Write-Row '@@OK 无挂起的重启请求'
                Write-Row ''
            }
            # 更新服务
            $wu = Get-Service wuauserv -ErrorAction SilentlyContinue
            Write-Row "Windows Update 服务 = $(if ($wu) { $wu.Status } else { '不存在' })"
            Write-Row ''
        } catch {
            Write-Row "（更新信息读取失败: $($_.Exception.Message)）"
            Write-Row ''
        }
    }

    # ---------------- 授权 ----------------
    Write-Row '@@T 系统授权'
    try {
        $lic = Get-CimInstance SoftwareLicensingProduct -ErrorAction SilentlyContinue | Where-Object { $_.PartialProductKey -and $_.ApplicationId -eq '55c92734-d682-4d71-983e-d6ec3f16059f' } | Select-Object -First 1
        if ($lic) {
            $status = switch ($lic.LicenseStatus) { 0 { '未授权' } 1 { '已授权' } 2 { 'OOB 宽限期' } 3 { '通知模式' } 4 { '宽限期' } 5 { '已通知' } 6 { '延长宽限期' } default { "$($lic.LicenseStatus)" } }
            Write-Row "产品 = $($lic.Name)"
            Write-Row "授权状态 = $status"
            Write-Row "部分密钥 = $($lic.PartialProductKey)"
            Write-Row "到期 = $($lic.GracePeriodRemaining) 分钟(宽限期剩余)"
            Write-Row ''
        }
    } catch { }

    # ---------------- 账户安全 ----------------
    Write-Row '@@T 账户与登录安全'
    try {
        $attempts = (Get-ItemProperty 'HKLM:\SECURITY\Policy\PolAdtEv' -ErrorAction SilentlyContinue)
    } catch { }
    try {
        $uac = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' -ErrorAction SilentlyContinue
        $reg = @{ 0 = '从不通知'; 1 = '询问(不降级)'; 2 = '总是通知'; 3 = '询问(降级)'; 4 = '总是通知(高)' }
        $lvl = $uac.ConsentPromptBehaviorAdmin
        Write-Row "UAC 管理员提示行为 = $lvl $(if ($reg.ContainsKey([int]$lvl)) { "($($reg[[int]$lvl]))" } else { '' })"
        Write-Row "UAC 总开关 = $($uac.EnableLUA) (1=开)"
        if ($uac.EnableLUA -eq 0) {
            Write-Row "@@WARN UAC 被关闭，权限提升无需通知，安全性降低"
            Write-Row ''
        }
    } catch { }
    try {
        $admins = Get-LocalGroupMember -Group 'Administrators' -ErrorAction SilentlyContinue
        if ($admins) {
            Write-Row "管理员组 = $($admins.Count) 个成员"
            foreach ($a in $admins) { Write-Row "  · $($a.Name) ($($a.ObjectClass))" }
            if ($admins.Count -gt 3) {
                Write-Row "@@WARN 管理员组有 $($admins.Count) 个成员，偏多"
            }
        }
    } catch {
        Write-Row '管理员组成员 = 读取失败（需管理员）'
    }
    Write-Row ''

    # ---------------- 关键安全设置 ----------------
    Write-Row '@@T 其他安全设置'
    try {
        $lsa = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa' -ErrorAction SilentlyContinue
        if ($lsa) {
            Write-Row "LmCompatibilityLevel = $($lsa.LmCompatibilityLevel) (建议 ≥3)"
            Write-Row "RunAsPPL = $($lsa.RunAsPPL) (1=LSASS 受保护)"
            if ($lsa.LmCompatibilityLevel -lt 3) { Write-Row "@@WARN LmCompatibilityLevel < 3，仍允许弱 NTLM 认证" ; Write-Row '' }
        }
    } catch { }
    try {
        $smb1 = Get-SmbServerConfiguration -ErrorAction SilentlyContinue
        if ($smb1) {
            Write-Row "SMBv1 = $(if ($smb1.EnableSMB1Protocol) { '已开启(不安全)' } else { '已关闭' })"
            Write-Row "SMB 签名 = $($smb1.RequireSecuritySignature)"
            if ($smb1.EnableSMB1Protocol) { Write-Row "@@WARN SMBv1 已开启，存在漏洞风险" ; Write-Row '' }
        }
    } catch { }
    try {
        $rdp = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server' -ErrorAction SilentlyContinue
        $rdpOn = ($rdp.fDenyTSConnections -eq 0)
        Write-Row "远程桌面 = $(if ($rdpOn) { '允许连接' } else { '已禁用' })"
        $global:ADFacts['RdpOk'] = $rdpOn
        $nla = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server\WinStations\RDP-Tcp' -ErrorAction SilentlyContinue
        if ($nla) { Write-Row "RDP NLA = $(if ($nla.UserAuthentication -eq 1) { '已启用' } else { '未启用(不安全)' })" }
        Write-Row ''
    } catch { }
    # 共享
    try {
        $shares = Get-SmbShare -ErrorAction SilentlyContinue | Where-Object { $_.Name -notmatch '\$$' }
        if ($shares) {
            Write-Row '@@TBL 共享名 | 路径 | 说明'
            foreach ($s in $shares) { Write-Row "| $($s.Name) | $($s.Path) | $($s.Description) |" }
            Write-Row ''
            Write-Row "@@NOTE 存在 $(@($shares).Count) 个自定义共享"
            Write-Row ''
        }
    } catch { }
}
