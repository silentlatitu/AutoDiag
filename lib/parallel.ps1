#requires -version 5.1
# ============================================================
#  AutoDiag 并行执行库 (dot-source common.ps1 之后加载)
#  单 PowerShell 进程内线程池并行, 兼容 PS 5.1, 无模块依赖
# ============================================================

$script:ADPool = $null

function Initialize-ADParallel {
    param([int]$Threads = 4)
    if ($script:ADPool) { return }
    if ($Threads -lt 1) { $Threads = 1 }
    if ($Threads -gt 16) { $Threads = 16 }
    $script:ADPool = [runspacefactory]::CreateRunspacePool(1, $Threads)
    $script:ADPool.ApartmentState = 'MTA'
    $script:ADPool.ThreadOptions  = 'ReuseThread'
    $script:ADPool.Open()
}

function Close-ADParallel {
    if ($script:ADPool) {
        try { $script:ADPool.Close(); $script:ADPool.Dispose() } catch { }
        $script:ADPool = $null
    }
}

function Invoke-ADParallel {
    <#
      并行跑一组脚本块
      输入: -Tasks @( @{ Name='x'; Script={...}; Args=@{...} }, ... )
      输出: 数组, 每项 @{ Name; Ok; Result; Error; Log; Ms; TimedOut }
    #>
    param(
        [object[]]$Tasks,
        [int]$TimeoutSec = 300,
        [int]$Threads = 4
    )
    if (-not $Tasks -or $Tasks.Count -eq 0) { return @() }
    Initialize-ADParallel -Threads $Threads
    $ctx = Get-ADRunContext
    $libPath = Join-Path $AD.Lib 'common.ps1'

    $jobs = [System.Collections.Generic.List[object]]::new()
    foreach ($t in $Tasks) {
        $name = if ($t.ContainsKey('Name') -and $t['Name']) { [string]$t['Name'] } else { 'task' }
        $body = $t['Script'].ToString()
        $targs = if ($t.ContainsKey('Args') -and $t['Args']) { $t['Args'] } else { @{} }
        $ps = [powershell]::Create()
        $ps.RunspacePool = $script:ADPool
        [void]$ps.AddScript({
            param($lib, $body, $a, $modName)
            try { . $lib } catch { }
            $global:ADModuleName = $modName
            $result = @()
            try {
                $sb = [scriptblock]::Create($body)
                $result = @(& $sb @a 2>&1)
            } catch {
                $result = @("[异常] $($_.Exception.Message)")
            }
            # 只回传基础类型, 避免序列化炸
            $result | ForEach-Object { "$_" }
        })
        [void]$ps.AddArgument($libPath)
        [void]$ps.AddArgument($body)
        [void]$ps.AddArgument($targs)
        [void]$ps.AddArgument($name)
        $h = $ps.BeginInvoke()
        $jobs.Add([pscustomobject]@{
            Name = $name; PS = $ps; Handle = $h
            Start = [System.Diagnostics.Stopwatch]::StartNew()
        })
    }

    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    $results = [System.Collections.Generic.List[object]]::new()

    while ($jobs.Count -gt 0) {
        $still = [System.Collections.Generic.List[object]]::new()
        foreach ($j in $jobs) {
            if ($j.Handle.IsCompleted) {
                $out = @()
                $err = ''
                try { $out = @($j.PS.EndInvoke($j.Handle)) } catch { $err = $_.Exception.Message }
                try { $j.PS.Dispose() } catch { }
                $j.Start.Stop()
                $results.Add([pscustomobject]@{
                    Name = $j.Name; Ok = ($err -eq ''); Result = $out
                    Error = $err; Ms = [int]$j.Start.ElapsedMilliseconds; TimedOut = $false
                })
            } else {
                $still.Add($j)
            }
        }
        $jobs = $still
        if ($jobs.Count -eq 0) { break }

        if ((Get-Date) -gt $deadline) {
            foreach ($j in $jobs) {
                try { $j.PS.Stop() } catch { }
                try { $j.PS.Dispose() } catch { }
                $j.Start.Stop()
                $results.Add([pscustomobject]@{
                    Name = $j.Name; Ok = $false; Result = @()
                    Error = "超时(${TimeoutSec}s)"; Ms = [int]$j.Start.ElapsedMilliseconds; TimedOut = $true
                })
            }
            $jobs.Clear()
            break
        }
        Start-Sleep -Milliseconds 120
    }
    return $results
}

function Invoke-ADSafeParallel {
    # Invoke-ADSafe 的超时分支用这个: 单任务并行 + 超时
    param([scriptblock]$Script, [hashtable]$ArgumentList = @{}, [int]$TimeoutSec = 60)
    $r = @(Invoke-ADParallel -Tasks @(@{ Name = 'safe'; Script = $Script; Args = $ArgumentList }) -TimeoutSec $TimeoutSec -Threads 1)
    if ($r.Count -eq 0) {
        return [pscustomobject]@{ Ok = $false; Result = @(); Error = '未返回结果' }
    }
    return [pscustomobject]@{ Ok = $r[0].Ok; Result = $r[0].Result; Error = $r[0].Error }
}
