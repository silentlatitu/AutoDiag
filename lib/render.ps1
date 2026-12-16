# ============================================================
#  AutoDiag 输出渲染库
#  模块输出 (逐行字符串) -> TXT / HTML / JSON
#  支持的指令行:
#    @@T   小节标题
#    @@TBL 列名1 | 列名2 | 列名3      (之后每一行是一个数据行, 到空行为止)
#    @@NOTE 灰字说明 (HTML 里是灰色小字)
#    @@WARN 警告 (进报告顶部警告区)
#    @@ERR  错误
#    @@OK   正常标志
#    @@BAD  异常标志
#    其它   普通行, 支持 key = value
# ============================================================

function ConvertFrom-ADModuleOutput {
    param([string[]]$Lines)
    $blocks = [System.Collections.Generic.List[object]]::new()
    $warns = [System.Collections.Generic.List[string]]::new()
    $errs  = [System.Collections.Generic.List[string]]::new()
    $i = 0
    while ($i -lt $Lines.Count) {
        $ln = [string]$Lines[$i]
        if ($ln -match '^@@T\s+(.*)$') {
            $blocks.Add([pscustomobject]@{ Kind = 'h'; Text = $Matches[1] })
        }
        elseif ($ln -match '^@@NOTE\s?(.*)$') {
            $blocks.Add([pscustomobject]@{ Kind = 'note'; Text = $Matches[1] })
        }
        elseif ($ln -match '^@@WARN\s?(.*)$') {
            $t = $Matches[1]; $warns.Add($t)
            $blocks.Add([pscustomobject]@{ Kind = 'warn'; Text = $t })
        }
        elseif ($ln -match '^@@ERR\s?(.*)$') {
            $t = $Matches[1]; $errs.Add($t)
            $blocks.Add([pscustomobject]@{ Kind = 'bad'; Text = $t })
        }
        elseif ($ln -match '^@@OK\s?(.*)$') {
            $blocks.Add([pscustomobject]@{ Kind = 'ok'; Text = $Matches[1] })
        }
        elseif ($ln -match '^@@BAD\s?(.*)$') {
            $t = $Matches[1]; $errs.Add($t)
            $blocks.Add([pscustomobject]@{ Kind = 'bad'; Text = $t })
        }
        elseif ($ln -match '^@@TBL\s+(.*)$') {
            $headers = $Matches[1].Split('|') | ForEach-Object { $_.Trim() }
            $rows = [System.Collections.Generic.List[object]]::new()
            $i++
            while ($i -lt $Lines.Count -and ([string]$Lines[$i]).Trim() -ne '' -and ([string]$Lines[$i]).Trim() -ne '|') {
                $raw = ([string]$Lines[$i]).Trim()
                # 支持 "| a | b |" 与 "a | b" 两种写法
                if ($raw.StartsWith('|')) { $raw = $raw.Substring(1) }
                if ($raw.EndsWith('|')) { $raw = $raw.Substring(0, $raw.Length - 1) }
                $cells = $raw.Split('|') | ForEach-Object { $_.Trim() }
                $rows.Add($cells)
                $i++
            }
            $blocks.Add([pscustomobject]@{ Kind = 'table'; Headers = $headers; Rows = $rows })
            continue
        }
        elseif ($ln.Trim() -eq '') {
            $blocks.Add([pscustomobject]@{ Kind = 'blank'; Text = '' })
        }
        else {
            if ($ln -match '^(?<k>[^=]+?)\s*=\s*(?<v>.*)$') {
                $blocks.Add([pscustomobject]@{ Kind = 'kv'; Key = $Matches['k'].Trim(); Text = $Matches['v'] })
            } else {
                $blocks.Add([pscustomobject]@{ Kind = 'p'; Text = $ln })
            }
        }
        $i++
    }
    return [pscustomobject]@{ Blocks = $blocks; Warnings = $warns; Errors = $errs }
}

function Format-ADBlockText {
    param($Block)
    switch ($Block.Kind) {
        'h'     { return @('', ('-' * 70), ('  ▍' + $Block.Text), ('-' * 70)) }
        'note'  { return @('  ' + $Block.Text) }
        'warn'  { return @('  [!!] ' + $Block.Text) }
        'bad'   { return @('  [XX] ' + $Block.Text) }
        'ok'    { return @('  [OK] ' + $Block.Text) }
        'blank' { return @('') }
        'kv'    { return @('  ' + [string]$Block.Key + '：' + [string]$Block.Text) }
        default { return @('  ' + $Block.Text) }
    }
}

function ConvertTo-ADPlainText {
    param($Parsed)
    $out = [System.Collections.Generic.List[string]]::new()
    foreach ($b in $Parsed.Blocks) {
        if ($b.Kind -eq 'table') {
            $rowsNorm = @()
            foreach ($r in $b.Rows) { $rowsNorm += ,([object[]]@($r)) }
            foreach ($l in (Format-ADTable -Headers $b.Headers -Rows $rowsNorm)) { $out.Add('  ' + $l) }
            $out.Add('')
        } else {
            foreach ($l in (Format-ADBlockText $b)) { $out.Add($l) }
        }
    }
    return $out.ToArray()
}

# ---------------- HTML ----------------
function Get-ADHtml {
    param([string]$Body, [string]$Title, [string]$SubTitle = '', [string]$ExtraCss = '')
    $enc = { param($s) [System.Net.WebUtility]::HtmlEncode([string]$s) }
    return @"
<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<title>$Title</title>
<style>
  :root{--bg:#0f1115;--card:#171a21;--fg:#e6e6e6;--dim:#9aa0a6;--ok:#39d353;--bad:#ff5c5c;--warn:#ffb020;--accent:#4aa8ff;}
  *{box-sizing:border-box}
  body{margin:0;padding:24px;background:var(--bg);color:var(--fg);font:14px/1.65 "Cascadia Mono","Consolas","Microsoft YaHei UI",monospace;}
  h1{font-size:22px;margin:0 0 4px;color:var(--accent)}
  .sub{color:var(--dim);font-size:13px;margin-bottom:18px}
  .card{background:var(--card);border:1px solid #242833;border-radius:10px;padding:16px 18px;margin:0 0 16px}
  .card h2{font-size:16px;margin:0 0 10px;color:var(--accent);border-left:3px solid var(--accent);padding-left:8px}
  .h3{color:#c8e1ff;margin:14px 0 6px;font-weight:600}
  .kv{display:flex;gap:8px;padding:1px 0}
  .kv .k{color:var(--dim);min-width:180px;flex:0 0 auto}
  .kv .v{color:var(--fg);word-break:break-all}
  .ok{color:var(--ok)} .bad{color:var(--bad)} .warn{color:var(--warn)} .note{color:var(--dim);font-size:12.5px}
  table{border-collapse:collapse;width:100%;margin:6px 0 10px;font-size:13px}
  th,td{border:1px solid #23283a;padding:4px 8px;text-align:left;vertical-align:top}
  th{background:#1e2331;color:#a9c7ff;position:sticky;top:0}
  tr:nth-child(even) td{background:#141821}
  .pill{display:inline-block;padding:0 7px;border-radius:9px;font-size:12px;line-height:18px;border:1px solid}
  .pill-ok{color:var(--ok);border-color:#2b5b33}
  .pill-bad{color:var(--bad);border-color:#5b2b2b}
  .pill-warn{color:var(--warn);border-color:#5b4a2b}
  pre{white-space:pre-wrap;word-break:break-all;margin:0}
  details summary{cursor:pointer;color:var(--accent)}
  .top-warn{border-color:#5b2b2b;background:#1d1416}
  .grid{display:grid;grid-template-columns:repeat(auto-fill,minmax(260px,1fr));gap:12px}
  .gauge{background:#12151c;border:1px solid #23283a;border-radius:8px;padding:10px 12px}
  .gauge .t{color:var(--dim);font-size:12px}
  .gauge .v{font-size:19px;font-weight:600;color:#d9e6ff}
  .bar{height:7px;border-radius:4px;background:#23283a;overflow:hidden;margin-top:6px}
  .bar>i{display:block;height:100%;background:linear-gradient(90deg,#3d7eff,#39d353)}
  .bar.w>i{background:linear-gradient(90deg,#ffb020,#ff5c5c)}
  footer{color:var(--dim);font-size:12px;margin-top:20px}
  $ExtraCss
</style>
</head>
<body>
$Body
</body>
</html>
"@
}

function ConvertTo-ADHtmlBody {
    param($Parsed, [string]$SectionTitle, [string]$Badge = '')
    $sb = [System.Text.StringBuilder]::new()
    [void]$sb.AppendLine('<div class="card">')
    [void]$sb.AppendLine("<h2>$([System.Net.WebUtility]::HtmlEncode($SectionTitle)) $Badge</h2>")
    $inTable = $false
    foreach ($b in $Parsed.Blocks) {
        if ($inTable -and $b.Kind -ne 'table') {
            # 表格已在 table 分支一次渲染完
        }
        switch ($b.Kind) {
            'h' {
                [void]$sb.AppendLine("<div class='h3'>$([System.Net.WebUtility]::HtmlEncode($b.Text))</div>")
            }
            'kv' {
                [void]$sb.AppendLine("<div class='kv'><span class='k'>$([System.Net.WebUtility]::HtmlEncode($b.Key))</span><span class='v'>$(Format-ADHtmlValue $b.Text)</span></div>")
            }
            'table' {
                $cellHeaders = @($b.Headers)
                $cellRows = @($b.Rows)
                [void]$sb.AppendLine('<table><thead><tr>')
                foreach ($h in $cellHeaders) { [void]$sb.AppendLine("<th>$([System.Net.WebUtility]::HtmlEncode([string]$h))</th>") }
                [void]$sb.AppendLine('</tr></thead><tbody>')
                foreach ($r in $cellRows) {
                    $cells = @($r)
                    [void]$sb.AppendLine('<tr>')
                    for ($col = 0; $col -lt $cellHeaders.Count; $col++) {
                        $cell = ''
                        if ($col -lt $cells.Count) { $cell = [string]$cells[$col] }
                        [void]$sb.AppendLine("<td>$(Format-ADHtmlValue $cell)</td>")
                    }
                    [void]$sb.AppendLine('</tr>')
                }
                [void]$sb.AppendLine('</tbody></table>')
            }
            'note' { [void]$sb.AppendLine("<div class='note'>$([System.Net.WebUtility]::HtmlEncode($b.Text))</div>") }
            'warn' { [void]$sb.AppendLine("<div class='warn'>⚠ $([System.Net.WebUtility]::HtmlEncode($b.Text))</div>") }
            'bad'  { [void]$sb.AppendLine("<div class='bad'>✖ $([System.Net.WebUtility]::HtmlEncode($b.Text))</div>") }
            'ok'   { [void]$sb.AppendLine("<div class='ok'>✔ $([System.Net.WebUtility]::HtmlEncode($b.Text))</div>") }
            'blank'{ [void]$sb.AppendLine('<div style="height:6px"></div>') }
            default {
                $t = [string]$b.Text
                [void]$sb.AppendLine("<div>$(Format-ADHtmlValue $t)</div>")
            }
        }
    }
    [void]$sb.AppendLine('</div>')
    return $sb.ToString()
}

function Format-ADHtmlValue {
    param([string]$Text)
    if ($null -eq $Text) { return '' }
    $h = [System.Net.WebUtility]::HtmlEncode($Text)
    # 状态词着色
    $h = $h -replace '(&lt;|＜)?正常(&gt;|＞)?', '<span class="ok">$1正常$2</span>'
    $h = $h -replace '(&lt;|＜)?异常(&gt;|＞)?', '<span class="bad">$1异常$2</span>'
    $h = $h -replace '(&lt;|＜)?缺失(&gt;|＞)?', '<span class="bad">$1缺失$2</span>'
    $h = $h -replace '(&lt;|＜)?警告(&gt;|＞)?', '<span class="warn">$1警告$2</span>'
    $h = $h -replace '(&lt;|＜)?超时(&gt;|＞)?', '<span class="warn">$1超时$2</span>'
    # 给 xx% 之类着色
    return $h
}
