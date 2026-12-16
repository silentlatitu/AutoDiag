#requires -version 5.1
# ============================================================
#  AutoDiag 共享库 —— 所有模块 dot-source 这个文件
#  提供: 路径/配置/日志/分节输出/安全执行/耗时统计/组件调用
# ============================================================

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Continue'
$ProgressPreference    = 'SilentlyContinue'

# ---------- 路径 ----------
$script:Root = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$global:AD = [pscustomobject]@{
    Root        = $script:Root
    Lib         = Join-Path $script:Root 'lib'
    ConfigDir   = Join-Path $script:Root 'config'
    Logs        = Join-Path $script:Root 'logs'
    State       = Join-Path $script:Root 'state'
    Temp        = Join-Path $script:Root 'temp'
    Tools       = Join-Path $script:Root 'tools'
    Src         = Join-Path $script:Root 'src'
}

# ---------- 配置 ----------
function Get-ADConfig {
    param([string]$Path)
    if (-not $Path) { $Path = Join-Path $AD.ConfigDir 'AutoDiag.config.psd1' }
    $cfg = Import-PowerShellDataFile -LiteralPath $Path
    # 补默认值, 防止改坏配置键
    if (-not $cfg.ContainsKey('Startup'))   { $cfg.Startup   = @{} }
    if (-not $cfg.ContainsKey('Output'))    { $cfg.Output    = @{} }
    return $cfg
}

function Resolve-ADPath {
    param([string]$Path)
    if (-not $Path) { return $null }
    return [System.Environment]::ExpandEnvironmentVariables($Path)
}

# ---------- 报告输出根目录 ----------
# 由 config\AutoDiag.config.psd1 的 Output.Root 决定
# 可用变量: $env:USERPROFILE / $env:LOCALAPPDATA 等, 也支持绝对路径
# 留空则退回桌面
function Get-ADDesktopPath {
    # 优先用配置里的 Output.Root
    $root = $null
    try {
        $cfgPath = Join-Path $AD.ConfigDir 'AutoDiag.config.psd1'
        if (Test-Path -LiteralPath $cfgPath) {
            $cfg = Import-PowerShellDataFile -LiteralPath $cfgPath
            if ($cfg.Output -and $cfg.Output.ContainsKey('Root')) {
                $root = [string]$cfg.Output.Root
            }
        }
    } catch { }
    if ($root) {
        $root = [System.Environment]::ExpandEnvironmentVariables($root)
        # 支持 ~ 前缀
        if ($root.StartsWith('~')) { $root = $env:USERPROFILE + $root.Substring(1) }
        if ($root) { return $root }
    }
    # 兜底: 桌面(旧行为)
    $d = [Environment]::GetFolderPath('Desktop')
    if (-not $d) {
        $d = (Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Shell Folders' -Name Desktop -ErrorAction SilentlyContinue).Desktop
    }
    if (-not $d) { $d = Join-Path $env:USERPROFILE 'Desktop' }
    return $d
}

# ---------- 运行上下文 ----------
$script:RunCtx = $null
function New-ADRunContext {
    param([string]$RunKind = 'auto')
    $stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
    $desk  = Get-ADDesktopPath
    $folder = Join-Path $desk 'AutoDiag'
    if (-not (Test-Path -LiteralPath $folder)) { New-Item -ItemType Directory -Path $folder -Force | Out-Null }
    $runDir = Join-Path $folder $stamp
    New-Item -ItemType Directory -Path $runDir -Force | Out-Null
    $script:RunCtx = [pscustomobject]@{
        Kind     = $RunKind
        Stamp    = $stamp
        DeskDir  = $folder
        RunDir   = $runDir
        Sections = [System.Collections.Generic.List[object]]::new()
        Warnings = [System.Collections.Generic.List[string]]::new()
        Errors   = [System.Collections.Generic.List[string]]::new()
        Modules  = [ordered]@{}
        Facts    = @{}          # 模块之间传递数据 (磁盘测速结果->环境评分)
        StartAt  = Get-Date
        Timer    = [System.Diagnostics.Stopwatch]::StartNew()
    }
    return $script:RunCtx
}

function Get-ADRunContext {
    if (-not $script:RunCtx) { return (New-ADRunContext) }
    return $script:RunCtx
}

# ---------- 中文宽度对齐 ----------
function Get-ADDisplayWidth {
    param([string]$Text)
    if ($null -eq $Text) { return 0 }
    $w = 0
    foreach ($ch in $Text.ToCharArray()) {
        $c = [int][char]$ch
        if (($c -ge 0x1100 -and $c -le 0x115F) -or
            ($c -ge 0x2E80 -and $c -le 0xA4CF) -or
            ($c -ge 0xAC00 -and $c -le 0xD7A3) -or
            ($c -ge 0xF900 -and $c -le 0xFAFF) -or
            ($c -ge 0xFE30 -and $c -le 0xFE4F) -or
            ($c -ge 0xFF00 -and $c -le 0xFF60) -or
            ($c -ge 0xFFE0 -and $c -le 0xFFE6)) { $w += 2 } else { $w += 1 }
    }
    return $w
}

function Format-ADTableCell {
    param([string]$Text, [int]$Width)
    if ($null -eq $Text) { $Text = '' }
    $w = Get-ADDisplayWidth $Text
    if ($w -ge $Width) { return $Text }
    return $Text + (' ' * ($Width - $w))
}

function Format-ADTable {
    param(
        [string[]]$Headers,
        [object[]]$Rows,
        [int[]]$MaxWidth
    )
    if (-not $Rows -or $Rows.Count -eq 0) { return @('  (无数据)') }
    $cols = $Headers.Count
    $widths = @()
    for ($i = 0; $i -lt $cols; $i++) {
        $w = Get-ADDisplayWidth $Headers[$i]
        foreach ($r in $Rows) {
            $v = [string]$r[$i]
            $vw = Get-ADDisplayWidth $v
            if ($vw -gt $w) { $w = $vw }
        }
        if ($MaxWidth -and $MaxWidth.Count -gt $i -and $MaxWidth[$i] -gt 0 -and $w -gt $MaxWidth[$i]) { $w = $MaxWidth[$i] }
        $widths += $w
    }
    $sb = [System.Collections.Generic.List[string]]::new()
    $line = ''
    for ($i = 0; $i -lt $cols; $i++) { $line += (Format-ADTableCell $Headers[$i] $widths[$i]) + '  ' }
    $sb.Add($line.TrimEnd())
    $line = ''
    for ($i = 0; $i -lt $cols; $i++) { $line += ('-' * $widths[$i]) + '  ' }
    $sb.Add($line.TrimEnd())
    foreach ($r in $Rows) {
        $line = ''
        for ($i = 0; $i -lt $cols; $i++) {
            $v = [string]$r[$i]
            $vw = Get-ADDisplayWidth $v
            if ($vw -gt $widths[$i]) {
                # 截断(按字符数近似)
                $keep = $widths[$i] - 3
                if ($keep -lt 1) { $keep = 1 }
                $v = $v.Substring(0, [math]::Min($keep, $v.Length)) + '...'
            }
            $line += (Format-ADTableCell $v $widths[$i]) + '  '
        }
        $sb.Add($line.TrimEnd())
    }
    return $sb.ToArray()
}

# ---------- 分节/条目 ----------
function Write-ADSay {
    param([string]$Message, [string]$Foreground = 'Gray')
    try { Write-Host $Message -ForegroundColor $Foreground } catch { }
}

function Write-ADSection {
    param([string]$Title, [string]$Key = '')
    $ctx = Get-ADRunContext
    $sec = [pscustomobject]@{ Title = $Title; Key = $Key; Lines = [System.Collections.Generic.List[string]]::new(); Subs = 0 }
    $ctx.Sections.Add($sec)
    Write-ADSay ''
    Write-ADSay ('=' * 78) 'Cyan'
    Write-ADSay ('  ' + $Title) 'Cyan'
    Write-ADSay ('=' * 78) 'Cyan'
    return $sec
}

function Add-ADLine {
    param([object]$Section, [string]$Text = '')
    if (-not $Section) {
        Write-ADSay $Text
        return
    }
    if ($null -eq $Text) { $Text = '' }
    $Text -split "`r?`n" | ForEach-Object {
        $Section.Lines.Add($_)
        Write-ADSay ('  ' + $_) 
    }
}

function Add-ADPair {
    param([object]$Section, [string]$Key, [object]$Value, [string]$Unit = '')
    if ($null -eq $Value) { $Value = '-' }
    $v = if ($Unit) { "$Value $Unit" } else { "$Value" }
    Add-ADLine $Section ("{0}：{1}" -f $Key, $v)
}

function Add-ADTable {
    param([object]$Section, [string[]]$Headers, [object[]]$Rows, [int[]]$MaxWidth)
    $t = Format-ADTable -Headers $Headers -Rows $Rows -MaxWidth $MaxWidth
    foreach ($l in $t) { Add-ADLine $Section $l }
}

function Add-ADWarning {
    param([string]$Text)
    $ctx = Get-ADRunContext
    $ctx.Warnings.Add($Text)
    Write-ADSay ("  [警告] " + $Text) 'Yellow'
}

function Add-ADErrorLine {
    param([string]$Text)
    $ctx = Get-ADRunContext
    $ctx.Errors.Add($Text)
    Write-ADSay ("  [错误] " + $Text) 'Red'
}

# ---------- 安全执行 ----------
function Invoke-ADSafe {
    <#
      执行一段脚本块, 捕获所有异常并返回结果对象
      .Result  输出对象数组
      .Ok      $true = 成功
      .Error   错误文本
      .Ms      耗时
      -TimeoutSec > 0 时用独立 PowerShell 子进程跑 (避免 Start-Job 的序列化坑),
      子进程超时会被 Kill 掉, 结果以保证可读的文本返回
    #>
    param(
        [scriptblock]$Script,
        [hashtable]$ArgumentList = @{},
        [int]$TimeoutSec = 0
    )
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $res = [pscustomobject]@{ Ok = $true; Result = @(); Error = $null; Ms = 0 }
    if ($TimeoutSec -gt 0) {
        if (Get-Command Invoke-ADSafeParallel -ErrorAction SilentlyContinue) {
            $pr = Invoke-ADSafeParallel -Script $Script -ArgumentList $ArgumentList -TimeoutSec $TimeoutSec
            $res.Ok = $pr.Ok; $res.Result = $pr.Result; $res.Error = $pr.Error
            $sw.Stop(); $res.Ms = [int]$sw.ElapsedMilliseconds
            return $res
        }
    }
    try {
        # 只收输出流, 不把错误流混进对象数组(否则对象会被 ErrorRecord 打乱)
        $res.Result = @(& $Script @ArgumentList)
    } catch {
        $res.Ok = $false
        $res.Error = $_.Exception.Message
    }
    $sw.Stop()
    $res.Ms = [int]$sw.ElapsedMilliseconds
    return $res
}
function Test-ADAdmin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    return ([Security.Principal.WindowsPrincipal]$id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-ADCim {
    param([string]$Class, [string]$Namespace = 'root/cimv2', [hashtable]$Filter, [int]$TimeoutSec = 30)
    $r = Invoke-ADSafe -TimeoutSec $TimeoutSec -Script {
        param($ns, $cls, $flt)
        $filterText = $null
        if ($flt -and $flt.Count -gt 0) {
            $parts = @()
            foreach ($k in $flt.Keys) { $parts += "$k='$($flt[$k])'" }
            $filterText = $parts -join ' AND '
        }
        if ($filterText) {
            Get-CimInstance -Namespace $ns -ClassName $cls -Filter $filterText -ErrorAction Stop
        } else {
            Get-CimInstance -Namespace $ns -ClassName $cls -ErrorAction Stop
        }
    } -ArgumentList @{ ns = $Namespace; cls = $Class; flt = $Filter }
    if ($r.Ok) {
        $items = @()
        foreach ($x in $r.Result) { $items += $x }
        return $items
    } else {
        return @()
    }
}

function Convert-ADBytes {
    param([double]$Bytes, [int]$Decimals = 2)
    if ($null -eq $Bytes -or $Bytes -le 0) { return '0 B' }
    $u = @('B','KB','MB','GB','TB','PB')
    $i = 0
    while ($Bytes -ge 1024 -and $i -lt $u.Count - 1) { $Bytes /= 1024; $i++ }
    return ('{0:N' + $Decimals + '} {1}') -f $Bytes, $u[$i]
}

# ---------- 取属性(对象可能缺字段) ----------
function Get-ADProp {
    param($Object, [string]$PropName, $Default = '-')
    if ($null -eq $Object) { return $Default }
    try {
        $p = $Object.PSObject.Properties[$PropName]
        if ($p -and $null -ne $p.Value) { return $p.Value }
        return $Default
    } catch {
        return $Default
    }
}

function Convert-ADToGb {    param([double]$Bytes, [int]$Decimals = 1)
    if ($null -eq $Bytes) { return 0 }
    return [math]::Round($Bytes / 1GB, $Decimals)
}

# ---------- 模块注册 ----------
function Register-ADModule {
    param([string]$Name, [string]$ScriptName, [scriptblock]$Body, [switch]$Heavy)
    $ctx = Get-ADRunContext
    $ctx.Modules[$Name] = [pscustomobject]@{
        Name   = $Name
        Script = $ScriptName
        Body   = $Body
        Heavy  = [bool]$Heavy
        Status = 'pending'
        ms     = 0
        Error  = $null
    }
}

# ---------- 外部命令 ----------
function Invoke-ADNative {
    <#
      调原生程序, 返回 [pscustomobject]@{ Ok; Out; Err; Code; Ms; TimedOut }
    #>
    param(
        [string]$FilePath,
        [string[]]$Arguments = @(),
        [int]$TimeoutMs = 30000,
        [string]$WorkDir
    )
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $FilePath
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError  = $true
    $psi.RedirectStandardInput  = $true
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow  = $true
    # 控制台程序默认走 OEM 代码页(中文系统 936), 强制 UTF-8 会乱码;
    # 这里保持系统默认, 由调用方按需转码
    try {
        $oemCp = [System.Globalization.CultureInfo]::CurrentCulture.TextInfo.OEMCodePage
        $psi.StandardOutputEncoding = [System.Text.Encoding]::GetEncoding($oemCp)
        $psi.StandardErrorEncoding  = [System.Text.Encoding]::GetEncoding($oemCp)
    } catch { }
    if ($WorkDir) { $psi.WorkingDirectory = $WorkDir }
    # PS 5.1 的 ProcessStartInfo 没有 ArgumentList, 手工拼引号
    if ($Arguments -and $Arguments.Count -gt 0) {
        $quoted = foreach ($a in $Arguments) {
            $s = [string]$a
            if ($s -eq '') { '""' }
            elseif ($s -match '[\s"]') { '"' + ($s -replace '"', '\"') + '"' }
            else { $s }
        }
        $psi.Arguments = ($quoted -join ' ')
    }
    $out = ''
    $err = ''
    $code = -1
    $timedOut = $false
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    try {
        $p = [System.Diagnostics.Process]::Start($psi)
        $outTask = $p.StandardOutput.ReadToEndAsync()
        $errTask = $p.StandardError.ReadToEndAsync()
        if (-not $p.WaitForExit($TimeoutMs)) {
            try { $p.Kill($true) } catch { }
            $timedOut = $true
        }
        # 等待异步读取完成
        [void]$outTask.Wait(3000)
        [void]$errTask.Wait(3000)
        if ($outTask.Status -eq 'RanToCompletion') { $out = $outTask.Result }
        if ($errTask.Status -eq 'RanToCompletion') { $err = $errTask.Result }
        if (-not $timedOut) { $code = $p.ExitCode }
        $p.Dispose()
    } catch {
        $err = $_.Exception.Message
    }
    $sw.Stop()
    return [pscustomobject]@{
        Ok       = ($code -eq 0 -and -not $timedOut)
        Out      = $out
        Err      = $err
        Code     = $code
        Ms       = [int]$sw.ElapsedMilliseconds
        TimedOut = $timedOut
    }
}

function Find-ADExe {
    param([string]$Name, [string[]]$ExtraPaths = @())
    $hits = [System.Collections.Generic.List[string]]::new()
    $c = Get-Command $Name -CommandType Application -ErrorAction SilentlyContinue
    if ($c) { foreach ($x in $c) { $hits.Add($x.Source.ToString()) } }
    foreach ($p in $ExtraPaths) {
        $ep = Resolve-ADPath $p
        if ($ep -and (Test-Path -LiteralPath $ep)) { $hits.Add((Resolve-Path -LiteralPath $ep).Path) }
    }
    return ($hits | Select-Object -Unique)
}

# ---------- 性能计数器 (无第三方依赖) ----------
function New-ADPerfCounters {
    $list = [System.Collections.Generic.List[System.Diagnostics.PerformanceCounter]]::new()
    $defs = @(
        @{ Cat = 'Processor'; Cnt = '% Processor Time'; Inst = '_Total' },
        @{ Cat = 'System';    Cnt = 'Processor Queue Length'; Inst = $null },
        @{ Cat = 'Memory';    Cnt = 'Available MBytes'; Inst = $null },
        @{ Cat = 'PhysicalDisk'; Cnt = '% Disk Time'; Inst = '_Total' },
        @{ Cat = 'PhysicalDisk'; Cnt = 'Avg. Disk Queue Length'; Inst = '_Total' },
        @{ Cat = 'PhysicalDisk'; Cnt = 'Disk Bytes/sec'; Inst = '_Total' },
        @{ Cat = 'Network Interface'; Cnt = 'Bytes Total/sec'; Inst = $null }
    )
    foreach ($d in $defs) {
        try {
            if ($d.Inst) {
                $pc = New-Object System.Diagnostics.PerformanceCounter($d.Cat, $d.Cnt, $d.Inst, $true)
            } else {
                $pc = New-Object System.Diagnostics.PerformanceCounter($d.Cat, $d.Cnt, $true)
            }
            $pc.NextValue() | Out-Null
            $list.Add($pc)
        } catch { }
    }
    return ,$list
}

function Get-ADCounterSample {
    param($Counters)
    $o = [ordered]@{}
    foreach ($pc in $Counters) {
        try {
            $k = "$($pc.CategoryName)/$($pc.CounterName)"
            $v = [math]::Round($pc.NextValue(), 2)
            $o[$k] = $v
        } catch { }
    }
    return $o
}

# ---------- 简易 JSON 落盘 ----------
function Save-ADJson {
    param([object]$Object, [string]$Path)
    $dir = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    ($Object | ConvertTo-Json -Depth 12 -Compress) | Set-Content -LiteralPath $Path -Encoding UTF8
}

function Read-ADJson {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    try { return (Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json) } catch { return $null }
}

Write-ADSay '  [库] common.ps1 已加载' 'DarkGray'
