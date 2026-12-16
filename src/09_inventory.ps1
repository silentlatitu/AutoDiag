# ============================================================
#  模块 09 —— 快照对比 (和上一次运行比, 看系统改了什么)
#  记录: 已安装软件 / 服务 / 驱动 / 自启动 / hosts 哈希
# ============================================================

function Get-ADInventory {
    $inv = [ordered]@{
        Stamp    = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
        IsAdmin  = (Test-ADAdmin)
        Software = @()
        Services = @()
        Drivers  = @()
        Startup  = @()
        HostsHash = ''
        OsBuild  = ''
    }
    try {
        $keys = @(
            'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
            'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
            'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
        )
        $names = @()
        foreach ($k in $keys) {
            try {
                $items = Get-ItemProperty $k -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName }
                foreach ($i in $items) { $names += "$($i.DisplayName)|$($i.DisplayVersion)" }
            } catch { }
        }
        $inv.Software = @($names | Sort-Object -Unique)
    } catch { }

    try {
        $inv.Services = @(Get-Service -ErrorAction SilentlyContinue | ForEach-Object { "$($_.Name)|$($_.Status)|$($_.StartType)" } | Sort-Object)
    } catch { }

    try {
        $inv.Drivers = @(Get-CimInstance Win32_SystemDriver -ErrorAction SilentlyContinue | ForEach-Object { "$($_.Name)|$($_.State)|$($_.StartMode)|$($_.PathName)" } | Sort-Object)
    } catch { }

    try {
        $st = @()
        $runKeys = @(
            'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run',
            'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\RunOnce',
            'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run',
            'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run'
        )
        foreach ($k in $runKeys) {
            try {
                $p = Get-ItemProperty $k -ErrorAction SilentlyContinue
                if ($p) {
                    foreach ($pn in $p.PSObject.Properties) {
                        if ($pn.Name -like 'PS*') { continue }
                        $st += "$k|$($pn.Name)|$(Resolve-ADPath $pn.Value)"
                    }
                }
            } catch { }
        }
        $inv.Startup = @($st | Sort-Object)
    } catch { }

    try {
        $hostsPath = Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'
        if (Test-Path -LiteralPath $hostsPath) {
            $inv.HostsHash = (Get-FileHash -LiteralPath $hostsPath -Algorithm SHA256).Hash
        }
    } catch { }

    try {
        $os = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
        if ($os) { $inv.OsBuild = "$($os.Caption) $($os.BuildNumber)" }
    } catch { }

    return $inv
}

function Compare-ADInventory {
    param($Old, $New, [string[]]$Fields)
    $diff = [ordered]@{}
    foreach ($f in $Fields) {
        $o = @()
        $n = @()
        if ($Old -and $Old.PSObject.Properties[$f]) { $o = @($Old.$f) }
        if ($New -and $New.PSObject.Properties[$f]) { $n = @($New.$f) }
        if ($f -eq 'HostsHash') {
            $diff[$f] = [pscustomobject]@{ Changed = ($o -ne $n); Added = @(); Removed = @() }
            continue
        }
        $added = @($n | Where-Object { $o -notcontains $_ })
        $removed = @($o | Where-Object { $n -notcontains $_ })
        $changed = @()
        # 服务状态变化: 同名前缀但状态不同
        if ($f -eq 'Services' -or $f -eq 'Drivers') {
            $oldMap = @{}
            foreach ($x in $o) { $k = ($x -split '\|')[0]; $oldMap[$k] = $x }
            $newMap = @{}
            foreach ($x in $n) { $k = ($x -split '\|')[0]; $newMap[$k] = $x }
            foreach ($k in $newMap.Keys) {
                if ($oldMap.ContainsKey($k) -and $oldMap[$k] -ne $newMap[$k]) {
                    $changed += "$k : $($oldMap[$k])  →  $($newMap[$k])"
                }
            }
        }
        $diff[$f] = [pscustomobject]@{ Changed = ($added.Count + $removed.Count + $changed.Count) -gt 0; Added = $added; Removed = $removed; Modified = $changed }
    }
    return $diff
}

function Invoke-ADModule-Inventory {
    param($Cfg)
    $ic = @{}
    if ($Cfg.InventoryConfig) { $ic = $Cfg.InventoryConfig }
    $fields = @('Software','Services','Drivers','Startup','HostsHash')
    if ($ic.CompareFields) { $fields = $ic.CompareFields }

    $snapPath = Join-Path $AD.State 'inventory_last.json'
    $prevPath = Join-Path $AD.State 'inventory_prev.json'

    Write-Row '@@T 系统快照'
    $inv = Get-ADInventory
    Write-Row "快照时间 = $($inv.Stamp)"
    Write-Row "系统版本 = $($inv.OsBuild)"
    Write-Row "已安装软件 = $(@($inv.Software).Count) 项"
    Write-Row "服务 = $(@($inv.Services).Count) 项"
    Write-Row "驱动 = $(@($inv.Drivers).Count) 项"
    Write-Row "自启动 = $(@($inv.Startup).Count) 项"
    Write-Row "hosts SHA256 = $($inv.HostsHash)"
    Write-Row ''

    $old = Read-ADJson -Path $snapPath
    if ($old -and -not ($old.PSObject.Properties['Stamp'])) { $old = $null }
    $oldIsAdmin = $true
    if ($old -and $old.PSObject.Properties['IsAdmin']) { $oldIsAdmin = [bool]$old.IsAdmin }
    if (-not $old) {
        Write-Row '@@NOTE 这是第一次运行，暂无可对比的历史快照。下次运行会显示变化。'
        Write-Row ''
    } elseif (-not $oldIsAdmin -and (Test-ADAdmin)) {
        Write-Row '@@NOTE 上次快照是在非管理员权限下生成的，条目数不一致，本次跳过对比。'
        Write-Row ''
    } else {
        Write-Row "@@T 与上次快照对比 (上次: $($old.Stamp))"
        $diff = Compare-ADInventory -Old $old -New $inv -Fields $fields
        $anyChange = $false
        foreach ($f in $diff.Keys) {
            $d = $diff[$f]
            if ($f -eq 'HostsHash') {
                if ($d.Changed) {
                    Write-Row "hosts 文件 = 已变更"
                    $anyChange = $true
                } else {
                    Write-Row "hosts 文件 = 无变化"
                }
                continue
            }
            if (-not $d.Changed) {
                Write-Row "$f = 无变化"
                continue
            }
            $anyChange = $true
            Write-Row "@@T $f 变化"
            if ($d.Added.Count -gt 0) {
                Write-Row "  新增 $(@($d.Added).Count) 项："
                foreach ($a in ($d.Added | Select-Object -First 15)) { Write-Row "    + $a" }
                if ($d.Added.Count -gt 15) { Write-Row "    ……还有 $(@($d.Added).Count - 15) 项" }
                Write-Row ''
            }
            if ($d.Removed.Count -gt 0) {
                Write-Row "  减少 $(@($d.Removed).Count) 项："
                foreach ($r in ($d.Removed | Select-Object -First 15)) { Write-Row "    - $r" }
                if ($d.Removed.Count -gt 15) { Write-Row "    ……还有 $(@($d.Removed).Count - 15) 项" }
                Write-Row ''
            }
            if ($d.Modified -and $d.Modified.Count -gt 0) {
                Write-Row "  状态变化 $(@($d.Modified).Count) 项："
                foreach ($m in ($d.Modified | Select-Object -First 10)) { Write-Row "    ~ $m" }
                Write-Row ''
            }
            $warnOnRemove = @()
            if ($ic.WarnOnRemove) { $warnOnRemove = $ic.WarnOnRemove }
            if ($d.Removed.Count -gt 0 -and $warnOnRemove -contains $f) {
                Write-Row "@@WARN $f 中少了 $(@($d.Removed).Count) 项，若你自己没卸载请注意"
                Write-Row ''
            }
            if ($d.Added.Count -gt 5 -and $f -eq 'Startup') {
                Write-Row "@@WARN 新增了 $(@($d.Added).Count) 条自启动项，请确认是否知情"
                Write-Row ''
            }
        }
        if (-not $anyChange) {
            Write-Row '@@OK 与上次相比系统状态没有变化'
            Write-Row ''
        }
    }

    # 落盘
    try {
        if (-not (Test-ADAdmin)) {
            Write-Row '@@NOTE 当前非管理员，快照不落盘(避免与管理员快照对比产生误报)。'
            Write-Row ''
        } else {
            $oldStamp = $null
            if ($old) { $oldStamp = $old.Stamp }
            if (Test-Path -LiteralPath $snapPath) {
                Copy-Item -LiteralPath $snapPath -Destination $prevPath -Force -ErrorAction SilentlyContinue
            }
            Save-ADJson -Object $inv -Path $snapPath
            Write-Row "@@NOTE 快照已保存: $snapPath"
            Write-Row ''
        }
    } catch {
        Write-Row "@@WARN 快照保存失败: $($_.Exception.Message)"
        Write-Row ''
    }
}
