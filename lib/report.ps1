# ============================================================
#  AutoDiag 报告生成
#  TXT / HTML / JSON 三份 + 清理旧报告
# ============================================================

function Get-ADSectionPlain {
    param($Ctx)
    $out = [System.Collections.Generic.List[string]]::new()
    foreach ($sec in $Ctx.Sections) {
        $out.Add('')
        $out.Add(('#' * 78))
        $out.Add('#  ' + $sec.Title)
        $out.Add(('#' * 78))
        $parsed = ConvertFrom-ADModuleOutput -Lines ([string[]]$sec.Lines.ToArray())
        foreach ($l in (ConvertTo-ADPlainText -Parsed $parsed)) { $out.Add($l) }
    }
    return $out
}

function Get-ADSectionHtml {
    param($Ctx, $Title, $Sub, $Score)
    . (Join-Path $AD.Lib 'render.ps1')

    $sb = [System.Text.StringBuilder]::new()
    [void]$sb.AppendLine("<h1>$Title</h1>")
    [void]$sb.AppendLine("<div class='sub'>$Sub</div>")

    # 顶部警告区
    $warns = @($Ctx.Warnings | Where-Object { $_ -and $_.Trim() } | Select-Object -Unique)
    if ($warns.Count -gt 0) {
        [void]$sb.AppendLine("<div class='card top-warn'><h2>⚠ 需要关注的问题 ($($warns.Count))</h2><ol>")
        foreach ($w in $warns) {
            [void]$sb.AppendLine("<li>$([System.Net.WebUtility]::HtmlEncode($w))</li>")
        }
        [void]$sb.AppendLine('</ol></div>')
    } else {
        [void]$sb.AppendLine("<div class='card'><h2>✔ 未发现问题</h2><div class='note'>所有检查项均在正常范围内。</div></div>")
    }

    # 评分卡片
    if ($Score) {
        [void]$sb.AppendLine("<div class='card'><h2>综合评分</h2><div class='grid'>")
        foreach ($k in $Score.Keys) {
            $v = [double]$Score[$k]
            $cls = if ($v -ge 70) { '' } else { 'w' }
            $color = if ($v -ge 85) { 'ok' } elseif ($v -ge 60) { 'warn' } else { 'bad' }
            [void]$sb.AppendLine("<div class='gauge'><div class='t'>$([System.Net.WebUtility]::HtmlEncode($k))</div><div class='v $color'>$v</div><div class='bar $cls'><i style='width:$v%'></i></div></div>")
        }
        [void]$sb.AppendLine('</div></div>')
    }

    # 导航
    [void]$sb.AppendLine("<div class='card'><h2>目录</h2><ol>")
    foreach ($sec in $Ctx.Sections) {
        $anchor = [System.Net.WebUtility]::HtmlEncode($sec.Key)
        [void]$sb.AppendLine("<li><a href='#$anchor' style='color:var(--accent)'>$([System.Net.WebUtility]::HtmlEncode($sec.Title))</a></li>")
    }
    [void]$sb.AppendLine('</ol></div>')

    # 每个模块
    foreach ($sec in $Ctx.Sections) {
        $parsed = ConvertFrom-ADModuleOutput -Lines ([string[]]$sec.Lines.ToArray())
        $m = $Ctx.Modules[$sec.Key]
        $badge = ''
        if ($m) {
            if ($m.Status -eq 'ok') { $badge = "<span class='pill pill-ok'>完成 " + [math]::Round($m.ms/1000,1) + "s</span>" }
            elseif ($m.Status -eq 'fail') { $badge = "<span class='pill pill-bad'>失败</span>" }
            else { $badge = "<span class='pill pill-warn'>$($m.Status)</span>" }
        }
        $body = ConvertTo-ADHtmlBody -Parsed $parsed -SectionTitle $sec.Title -Badge $badge
        [void]$sb.AppendLine("<div id='$([System.Net.WebUtility]::HtmlEncode($sec.Key))'>$body</div>")
    }

    [void]$sb.AppendLine("<footer>由 AutoDiag 生成 · $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') · 机器名 $env:COMPUTERNAME</footer>")
    return $sb.ToString()
}

function Write-ADReports {
    param($Ctx, $Cfg, [string]$Mode)

    $runDir = $Ctx.RunDir
    if (-not (Test-Path -LiteralPath $runDir)) { New-Item -ItemType Directory -Path $runDir -Force | Out-Null }

    $base = "AutoDiag_$($Ctx.Stamp)"
    $txtPath  = Join-Path $runDir "$base.txt"
    $htmlPath = Join-Path $runDir "$base.html"
    $jsonPath = Join-Path $runDir "$base.json"

    # ---------- TXT ----------
    $lines = [System.Collections.Generic.List[string]]::new()
    $lines.Add('=' * 78)
    $lines.Add('  AutoDiag · 系统综合诊断报告')
    $lines.Add('=' * 78)
    $lines.Add("生成时间 : $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')")
    $lines.Add("运行模式 : $Mode")
    $lines.Add("计算机名 : $env:COMPUTERNAME")
    $lines.Add("用户     : $env:USERDOMAIN\$env:USERNAME")
    $lines.Add("管理员   : $(if (Test-ADAdmin) { '是' } else { '否' })")
    $lines.Add("耗时     : $([math]::Round($Ctx.Timer.Elapsed.TotalSeconds,1)) 秒")
    $lines.Add('')
    $warns = @($Ctx.Warnings | Where-Object { $_ -and $_.Trim() } | Select-Object -Unique)
    $lines.Add('-' * 78)
    $lines.Add("  需要关注的问题：$($warns.Count) 项")
    $lines.Add('-' * 78)
    if ($warns.Count -eq 0) {
        $lines.Add('  未发现问题')
    } else {
        $i = 0
        foreach ($w in $warns) { $i++; $lines.Add("  $i. $w") }
    }
    $lines.Add('')
    foreach ($l in (Get-ADSectionPlain -Ctx $Ctx)) { $lines.Add($l) }
    $lines.Add('')
    $lines.Add('=' * 78)
    $lines.Add('  报告结束')
    $lines.Add('=' * 78)

    # 用 UTF8 带 BOM 写, 记事本直接能看中文
    $sw = New-Object System.IO.StreamWriter($txtPath, $false, (New-Object System.Text.UTF8Encoding($true)))
    try {
        foreach ($l in $lines) { $sw.WriteLine($l) }
    } finally { $sw.Dispose() }

    # ---------- HTML ----------
    $score = $null
    if ($global:ADFacts['Scores']) { $score = $global:ADFacts['Scores'] }
    $tbody = Get-ADSectionHtml -Ctx $Ctx -Title 'AutoDiag · 系统综合诊断报告' -Sub "生成于 $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') · 模式 $Mode · 耗时 $([math]::Round($Ctx.Timer.Elapsed.TotalSeconds,1)) 秒 · 机器 $env:COMPUTERNAME" -Score $score
    $html = Get-ADHtml -Body $tbody -Title "AutoDiag 报告 $($Ctx.Stamp)"
    $html | Set-Content -LiteralPath $htmlPath -Encoding UTF8

    # ---------- JSON ----------
    $json = [ordered]@{
        stamp    = $Ctx.Stamp
        mode     = $Mode
        machine  = $env:COMPUTERNAME
        user     = "$env:USERDOMAIN\$env:USERNAME"
        isAdmin  = (Test-ADAdmin)
        durationSec = [math]::Round($Ctx.Timer.Elapsed.TotalSeconds, 1)
        warnings = $warns
        modules  = @($Ctx.Modules.Values | ForEach-Object {
            [ordered]@{ name = $_.Name; status = $_.Status; ms = $_.ms; error = $_.Error }
        })
        facts    = $global:ADFacts
    }
    Save-ADJson -Object $json -Path $jsonPath

    # ---------- 最新快捷方式 ----------
    try {
        $latest = Join-Path $Ctx.DeskDir '最新报告.html'
        Copy-Item -LiteralPath $htmlPath -Destination $latest -Force -ErrorAction SilentlyContinue
    } catch { }

    return @($txtPath, $htmlPath, $jsonPath)
}

function Remove-ADOldReports {
    param($Cfg, $Ctx)
    $keep = 10
    if ($Cfg.Output -and $Cfg.Output.KeepReports) { $keep = [int]$Cfg.Output.KeepReports }
    $desk = $Ctx.DeskDir
    if (-not (Test-Path -LiteralPath $desk)) { return }
    $dirs = Get-ChildItem -LiteralPath $desk -Directory -ErrorAction SilentlyContinue | Sort-Object Name -Descending
    if ($dirs.Count -gt $keep) {
        $toRemove = $dirs | Select-Object -Skip $keep
        foreach ($d in $toRemove) {
            try {
                $abs = $d.FullName
                if ($abs -like "$desk\*") { Remove-Item -LiteralPath $abs -Recurse -Force -ErrorAction SilentlyContinue }
            } catch { }
        }
    }
    # 内部日志
    $keepDays = 30
    if ($Cfg.Output -and $Cfg.Output.KeepLogsDays) { $keepDays = [int]$Cfg.Output.KeepLogsDays }
    $cut = (Get-Date).AddDays(-$keepDays)
    try {
        Get-ChildItem -LiteralPath $AD.Logs -File -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -lt $cut } |
            ForEach-Object {
                if ($_.FullName -like "$($AD.Logs)\*") { Remove-Item -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue }
            }
    } catch { }
}
