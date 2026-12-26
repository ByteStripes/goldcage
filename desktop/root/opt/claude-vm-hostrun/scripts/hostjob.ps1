# claude-vm-hostrun Windows 宿主机任务执行与管理引擎（PowerShell 5.1+ 原生实现，无需 tmux / WSL）
# 由 setup-host.ps1 部署到 $HOME\.config\claude-vm-hostrun\hostjob.ps1，供容器内 hostrun 通过 SSH 调用。
param(
    [string]$Action = '',
    [string]$Name   = '-',
    [string]$Arg3   = '',
    [string]$Arg4   = '',
    [string]$Arg5   = '',
    [string]$Arg6   = '',
    [string]$Arg7   = ''
)

$ProgressPreference = 'SilentlyContinue'
$ErrorActionPreference = 'Continue'
$utf8NoBom = New-Object Text.UTF8Encoding($false)
$utf8Bom   = New-Object Text.UTF8Encoding($true)
[Console]::InputEncoding  = $utf8NoBom
[Console]::OutputEncoding = $utf8NoBom
$OutputEncoding           = $utf8NoBom

if (-not $HOME) { $HOME = $env:USERPROFILE }
if (-not $HOME) { exit 2 }

$J = Join-Path $HOME '.cache\vmjobs'
$ConfDir = Join-Path $HOME '.config\claude-vm-hostrun'
$ManifestFile = Join-Path $ConfDir 'manifest'
New-Item -ItemType Directory -Force -Path $J | Out-Null

function Dec([string]$s) {
    if (-not $s -or $s -eq '-') { return '' }
    return $utf8NoBom.GetString([Convert]::FromBase64String($s))
}

function Refresh-HostPath {
    $m = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    $u = [Environment]::GetEnvironmentVariable('Path', 'User')
    $extra = @(
        (Join-Path $HOME '.local\bin'),
        (Join-Path $HOME 'scoop\shims'),
        (Join-Path $HOME '.cargo\bin'),
        (Join-Path $HOME 'go\bin'),
        $(if ($env:APPDATA) { Join-Path $env:APPDATA 'npm' }),
        $(if ($env:LOCALAPPDATA) { Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Links' }),
        $(if ($env:LOCALAPPDATA) { Join-Path $env:LOCALAPPDATA 'Programs\Python\Launcher' }),
        $(if ($env:ProgramFiles) { Join-Path $env:ProgramFiles 'Git\cmd' }),
        $(if ($env:ProgramFiles) { Join-Path $env:ProgramFiles 'Git\bin' })
    ) | Where-Object { $_ -and (Test-Path -LiteralPath $_) }
    $parts = New-Object System.Collections.Generic.List[string]
    $seen = @{}
    foreach ($p in ((@($m, $u) + $extra + @($env:Path)) -join ';' -split ';')) {
        $t = $p.Trim()
        if ($t -and -not $seen.ContainsKey($t.ToLowerInvariant())) {
            $seen[$t.ToLowerInvariant()] = $true
            $parts.Add($t)
        }
    }
    $env:Path = $parts -join ';'
}

function Test-JobKnown([string]$n) {
    return (Test-Path -LiteralPath (Join-Path $J "$n.meta")) -or
           (Test-Path -LiteralPath (Join-Path $J "$n.log")) -or
           (Test-Path -LiteralPath (Join-Path $J "$n.out"))
}

function Test-JobRunning([string]$n) {
    if (Test-Path -LiteralPath (Join-Path $J "$n.exit")) { return $false }
    $pf = Join-Path $J "$n.pid"
    if (-not (Test-Path -LiteralPath $pf)) { return $false }
    try {
        $raw = ([IO.File]::ReadAllText($pf)).Trim()
        $parts = $raw -split '\|'
        $procId = 0
        if (-not [int]::TryParse($parts[0], [ref]$procId) -or $procId -le 0) { return $false }
        $p = Get-Process -Id $procId -ErrorAction SilentlyContinue
        if (-not $p) { return $false }
        if ($parts.Count -ge 2 -and $parts[1]) {
            $savedTicks = 0L
            if ([long]::TryParse($parts[1], [ref]$savedTicks) -and $savedTicks -gt 0) {
                if ([math]::Abs($p.StartTime.Ticks - $savedTicks) -gt 50000000L) { return $false }
            }
        }
        return $true
    } catch {
        return $false
    }
}

function Get-JobMeta([string]$n, [string]$key) {
    $mf = Join-Path $J "$n.meta"
    if (-not (Test-Path -LiteralPath $mf)) { return '' }
    foreach ($line in [IO.File]::ReadAllLines($mf, $utf8NoBom)) {
        if ($line.StartsWith("$key=")) { return $line.Substring($key.Length + 1) }
    }
    return ''
}

function Get-JobCode([string]$n) {
    $ef = Join-Path $J "$n.exit"
    if (Test-Path -LiteralPath $ef) {
        $v = 1
        if ([int]::TryParse(([IO.File]::ReadAllText($ef)).Trim(), [ref]$v)) { return $v }
        return 1
    }
    return 143
}

function Drop-Job([string]$n) {
    if (-not $n -or $n.Contains('/') -or $n.Contains('\') -or $n.StartsWith('.')) { return }
    foreach ($ext in @('runner.ps1', 'cmd.txt', 'out', 'err', 'log', 'exit', 'meta', 'pid', 'childpid')) {
        $f = Join-Path $J "$n.$ext"
        if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue }
    }
}

function Prune-Jobs {
    $now = Get-Date
    Get-ChildItem -LiteralPath $J -Filter '*.meta' -ErrorAction SilentlyContinue | ForEach-Object {
        $b = [IO.Path]::GetFileNameWithoutExtension($_.Name)
        if (Test-JobRunning $b) { return }
        $age = $now - $_.LastWriteTime
        if (($b.StartsWith('fg-') -and $age.TotalMinutes -gt 10) -or ($age.TotalDays -gt 7)) {
            Drop-Job $b
        }
    }
}

function Emit-File([string]$path, [int]$fd, [hashtable]$offsets) {
    if (-not (Test-Path -LiteralPath $path)) { return }
    $off = if ($offsets.ContainsKey($path)) { [long]$offsets[$path] } else { 0L }
    $fs = $null
    try {
        $fs = New-Object IO.FileStream($path, [IO.FileMode]::Open, [IO.FileAccess]::Read, ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
        $len = $fs.Length
        if ($len -gt $off) {
            [void]$fs.Seek($off, [IO.SeekOrigin]::Begin)
            $outStream = if ($fd -eq 2) { [Console]::OpenStandardError() } else { [Console]::OpenStandardOutput() }
            $buf = New-Object byte[] 8192
            $rem = $len - $off
            while ($rem -gt 0) {
                $toRead = [int][math]::Min($buf.Length, $rem)
                $r = $fs.Read($buf, 0, $toRead)
                if ($r -le 0) { break }
                $outStream.Write($buf, 0, $r)
                $off += $r
                $rem -= $r
            }
            $outStream.Flush()
            $offsets[$path] = $off
        }
    } catch { } finally {
        if ($fs) { $fs.Dispose() }
    }
}

function Follow-Job([string]$n, [int]$limitSec) {
    $offsets = @{}
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $outFile = Join-Path $J "$n.out"
    $errFile = Join-Path $J "$n.err"
    $logFile = Join-Path $J "$n.log"
    $exitFile = Join-Path $J "$n.exit"
    $i = 0
    while ($true) {
        $fin = (Test-Path -LiteralPath $exitFile) -or (-not (Test-JobRunning $n))
        Emit-File $outFile 1 $offsets
        Emit-File $errFile 2 $offsets
        Emit-File $logFile 1 $offsets
        if ($fin) {
            Start-Sleep -Milliseconds 30
            Emit-File $outFile 1 $offsets
            Emit-File $errFile 2 $offsets
            Emit-File $logFile 1 $offsets
            break
        }
        if ($limitSec -gt 0 -and $sw.Elapsed.TotalSeconds -ge $limitSec) { return 124 }
        if ($i -lt 40) { Start-Sleep -Milliseconds 50; $i++ } else { Start-Sleep -Milliseconds 250 }
    }
    return (Get-JobCode $n)
}

function Show-Tail([string]$n, [int]$lines) {
    $lf = Join-Path $J "$n.log"
    $of = Join-Path $J "$n.out"
    $ef = Join-Path $J "$n.err"
    if (Test-Path -LiteralPath $lf) {
        Get-Content -LiteralPath $lf -Encoding UTF8 -Tail $lines -ErrorAction SilentlyContinue | ForEach-Object { Write-Output $_ }
    } else {
        if (Test-Path -LiteralPath $of) {
            Get-Content -LiteralPath $of -Encoding UTF8 -Tail $lines -ErrorAction SilentlyContinue | ForEach-Object { Write-Output $_ }
        }
        if ((Test-Path -LiteralPath $ef) -and ((Get-Item -LiteralPath $ef).Length -gt 0)) {
            Write-Output '--- 错误输出 ---'
            Get-Content -LiteralPath $ef -Encoding UTF8 -Tail $lines -ErrorAction SilentlyContinue | ForEach-Object { Write-Output $_ }
        }
    }
}

function Stop-JobTree([string]$n) {
    $killed = $false
    foreach ($pf in @((Join-Path $J "$n.childpid"), (Join-Path $J "$n.pid"))) {
        if (Test-Path -LiteralPath $pf) {
            $raw = ([IO.File]::ReadAllText($pf)).Trim()
            $procId = 0
            if ([int]::TryParse(($raw -split '\|')[0], [ref]$procId) -and $procId -gt 0) {
                & "$env:SystemRoot\System32\taskkill.exe" /PID $procId /T /F *> $null
                if ($LASTEXITCODE -eq 0) { $killed = $true }
            }
        }
    }
    return $killed
}

switch ($Action) {
    '_worker' {
        $mode     = $Arg3
        $cwdWin   = Dec $Arg4
        $pipeName = if ($Arg5 -and $Arg5 -ne '-' -and $Arg5 -ne 'NONE') { $Arg5 } else { '' }

        $selfProc = Get-Process -Id $PID -ErrorAction SilentlyContinue
        $ticks = if ($selfProc) { $selfProc.StartTime.Ticks } else { 0 }
        [IO.File]::WriteAllText((Join-Path $J "$Name.pid"), "$PID|$ticks", $utf8NoBom)

        Refresh-HostPath
        $env:MSYS_NO_PATHCONV = '1'
        $env:PYTHONUTF8       = '1'
        $env:PYTHONIOENCODING = 'utf-8'

        $cmdFile = Join-Path $J "$Name.cmd.txt"
        $cmdText = [IO.File]::ReadAllText($cmdFile, $utf8NoBom)
        $rc = 1

        try {
            Set-Location -LiteralPath $cwdWin -ErrorAction Stop
        } catch {
            [IO.File]::WriteAllText((Join-Path $J "$Name.exit"), "97`n", $utf8NoBom)
            exit 97
        }

        $pwsh = (Get-Command pwsh.exe -ErrorAction SilentlyContinue).Source
        $gitBash = @(
            "$env:ProgramFiles\Git\bin\bash.exe",
            "${env:ProgramFiles(x86)}\Git\bin\bash.exe",
            "$env:LOCALAPPDATA\Programs\Git\bin\bash.exe"
        ) | Where-Object { $_ -and (Test-Path -LiteralPath $_) } | Select-Object -First 1

        $fileName  = ''
        $arguments = ''
        $subScript  = Join-Path $J "$Name.sub.ps1"
        $userScript = Join-Path $J "$Name.user.ps1"
        $subSh      = Join-Path $J "$Name.sub.sh"
        $subBat     = Join-Path $J "$Name.sub.cmd"

        if ($cmdText.StartsWith("__ARGV__`n")) {
            $staticArgvRunner = @'
param([string]$CmdPath)
$ProgressPreference = 'SilentlyContinue'
$ErrorActionPreference = 'Continue'
$u8 = New-Object Text.UTF8Encoding($false)
[Console]::InputEncoding = [Console]::OutputEncoding = $OutputEncoding = $u8
$raw = [IO.File]::ReadAllText($CmdPath, $u8)
$argv = @(($raw.Substring(9) -split "`n") | Where-Object { $_ -ne '' } | ForEach-Object { $u8.GetString([Convert]::FromBase64String($_)) })
$exe = $argv[0]
$rest = if ($argv.Count -gt 1) { $argv[1..($argv.Count - 1)] } else { @() }
$global:LASTEXITCODE = 0
& $exe @rest
if ($null -ne $LASTEXITCODE -and $LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
elseif (-not $?) { exit 1 }
else { exit 0 }
'@
            [IO.File]::WriteAllText($subScript, $staticArgvRunner, $utf8Bom)
            $shellExe  = if ($pwsh) { $pwsh } else { "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" }
            $fileName  = $shellExe
            $arguments = "-NoProfile -NonInteractive -ExecutionPolicy Bypass -OutputFormat Text -File `"$subScript`" `"$cmdFile`""
        } else {
            $tokens = $null; $parseErrs = $null
            [void][System.Management.Automation.Language.Parser]::ParseInput($cmdText, [ref]$tokens, [ref]$parseErrs)
            $usePosixFallback = ($parseErrs -and $parseErrs.Count -gt 0 -and -not $pwsh)
            if ($usePosixFallback -and $gitBash) {
                [IO.File]::WriteAllText($subSh, ($cmdText -replace "`r`n", "`n"), $utf8NoBom)
                $fileName  = $gitBash
                $arguments = "`"$subSh`""
            } elseif ($usePosixFallback) {
                [IO.File]::WriteAllText($subBat, "@echo off`r`nchcp 65001 >nul`r`n$cmdText`r`n", $utf8NoBom)
                $fileName  = "$env:SystemRoot\System32\cmd.exe"
                $arguments = "/d /c `"$subBat`""
            } else {
                [IO.File]::WriteAllText($userScript, $cmdText, $utf8Bom)
                $staticPsRunner = @'
param([string]$UserPs1)
$ProgressPreference = 'SilentlyContinue'
$ErrorActionPreference = 'Continue'
$u8 = New-Object Text.UTF8Encoding($false)
[Console]::InputEncoding = [Console]::OutputEncoding = $OutputEncoding = $u8
$global:LASTEXITCODE = 0
& $UserPs1
if ($null -ne $LASTEXITCODE -and $LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
elseif (-not $?) { exit 1 }
else { exit 0 }
'@
                [IO.File]::WriteAllText($subScript, $staticPsRunner, $utf8Bom)
                $shellExe  = if ($pwsh) { $pwsh } else { "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" }
                $fileName  = $shellExe
                $arguments = "-NoProfile -NonInteractive -ExecutionPolicy Bypass -OutputFormat Text -File `"$subScript`" `"$userScript`""
            }
        }

        $psi = New-Object Diagnostics.ProcessStartInfo
        $psi.FileName               = $fileName
        $psi.Arguments              = $arguments
        $psi.WorkingDirectory       = $cwdWin
        $psi.UseShellExecute        = $false
        $psi.CreateNoWindow         = $true
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError  = $true
        $psi.RedirectStandardInput  = [bool]$pipeName

        $proc = New-Object Diagnostics.Process
        $proc.StartInfo = $psi

        $pumpCode = {
            param([IO.Stream]$src, [IO.Stream]$dst, [object]$sync)
            $b = New-Object byte[] 4096
            try {
                while (($r = $src.Read($b, 0, $b.Length)) -gt 0) {
                    if ($sync) {
                        [Threading.Monitor]::Enter($sync)
                        try { $dst.Write($b, 0, $r); $dst.Flush() } finally { [Threading.Monitor]::Exit($sync) }
                    } else {
                        $dst.Write($b, 0, $r); $dst.Flush()
                    }
                }
            } catch { }
        }

        $fsOut = $null; $fsErr = $null; $pipeSrv = $null
        $ps1 = $null; $ps2 = $null; $psIn = $null
        try {
            $pipeSrv = if ($pipeName) { New-Object IO.Pipes.NamedPipeServerStream($pipeName, [IO.Pipes.PipeDirection]::In, 1) } else { $null }
            [void]$proc.Start()
            [IO.File]::WriteAllText((Join-Path $J "$Name.childpid"), "$($proc.Id)", $utf8NoBom)

            $share = [IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete
            if ($mode -eq 'bg') {
                $fsOut = New-Object IO.FileStream((Join-Path $J "$Name.log"), [IO.FileMode]::Append, [IO.FileAccess]::Write, $share)
                $syncObj = New-Object Object
                $ps1 = [PowerShell]::Create().AddScript($pumpCode).AddArgument($proc.StandardOutput.BaseStream).AddArgument($fsOut).AddArgument($syncObj)
                $ps2 = [PowerShell]::Create().AddScript($pumpCode).AddArgument($proc.StandardError.BaseStream).AddArgument($fsOut).AddArgument($syncObj)
            } else {
                $fsOut = New-Object IO.FileStream((Join-Path $J "$Name.out"), [IO.FileMode]::Append, [IO.FileAccess]::Write, $share)
                $fsErr = New-Object IO.FileStream((Join-Path $J "$Name.err"), [IO.FileMode]::Append, [IO.FileAccess]::Write, $share)
                $ps1 = [PowerShell]::Create().AddScript($pumpCode).AddArgument($proc.StandardOutput.BaseStream).AddArgument($fsOut).AddArgument($null)
                $ps2 = [PowerShell]::Create().AddScript($pumpCode).AddArgument($proc.StandardError.BaseStream).AddArgument($fsErr).AddArgument($null)
            }
            $h1 = $ps1.BeginInvoke()
            $h2 = $ps2.BeginInvoke()

            if ($pipeSrv) {
                $inCode = {
                    param([IO.Pipes.NamedPipeServerStream]$srv, [IO.Stream]$dst)
                    try {
                        $srv.WaitForConnection()
                        $b = New-Object byte[] 4096
                        while (($r = $srv.Read($b, 0, $b.Length)) -gt 0) {
                            $dst.Write($b, 0, $r); $dst.Flush()
                        }
                    } catch { } finally {
                        try { $dst.Close() } catch { }
                        try { $srv.Dispose() } catch { }
                    }
                }
                $psIn = [PowerShell]::Create().AddScript($inCode).AddArgument($pipeSrv).AddArgument($proc.StandardInput.BaseStream)
                $null = $psIn.BeginInvoke()
            }

            $proc.WaitForExit()
            while (-not $h1.IsCompleted -or -not $h2.IsCompleted) { Start-Sleep -Milliseconds 20 }
            $rc = $proc.ExitCode
            if ($mode -eq 'bg' -and $fsOut) {
                $tailBytes = $utf8NoBom.GetBytes("EXIT=$rc`n")
                $fsOut.Write($tailBytes, 0, $tailBytes.Length)
                $fsOut.Flush()
            }
        } catch {
            $rc = 1
        } finally {
            if ($ps1)   { $ps1.Dispose() }
            if ($ps2)   { $ps2.Dispose() }
            if ($psIn)  { $psIn.Dispose() }
            if ($fsOut) { $fsOut.Dispose() }
            if ($fsErr) { $fsErr.Dispose() }
            Remove-Item -LiteralPath $subScript, $userScript, $subSh, $subBat -Force -ErrorAction SilentlyContinue
            [IO.File]::WriteAllText((Join-Path $J "$Name.exit"), "$rc`n", $utf8NoBom)
        }
        exit $rc
    }

    'run' {
        $mode     = $Arg3
        $cwd      = Dec $Arg4
        $cmd      = Dec $Arg5
        $vm       = Dec $Arg6
        $useStdin = ($Arg7 -eq '1' -and $mode -eq 'fg')

        $cwdWin = ($cwd -replace '/', '\')
        if ($cwdWin -match '^[A-Za-z]:$') { $cwdWin = "$cwdWin\" }
        if (-not (Test-Path -LiteralPath $cwdWin -PathType Container)) {
            [Console]::Error.WriteLine("宿主机上不存在目录：$cwd")
            exit 97
        }
        if (Test-JobRunning $Name) {
            [Console]::Error.WriteLine("宿主机上已经有同名任务在运行：$Name")
            exit 4
        }
        Prune-Jobs
        Drop-Job $Name

        $cmdFile  = Join-Path $J "$Name.cmd.txt"
        $metaFile = Join-Path $J "$Name.meta"
        $pidFile  = Join-Path $J "$Name.pid"
        $outFile  = Join-Path $J "$Name.out"
        $errFile  = Join-Path $J "$Name.err"
        $logFile  = Join-Path $J "$Name.log"
        $pipeArg  = if ($useStdin) { "vmjobs-$Name-$PID" } else { 'NONE' }

        [IO.File]::WriteAllText($cmdFile, $cmd, $utf8NoBom)
        $summary = ($cmd -replace "[\r\n]+", ' ; ')
        if ($summary.Length -gt 160) { $summary = $summary.Substring(0, 160) }
        $metaLines = @(
            "start=$((Get-Date).ToString('yyyy-MM-dd HH:mm:ss'))",
            "mode=$mode",
            "vm=$vm",
            "cwd=$cwd",
            "cmd=$summary"
        )
        [IO.File]::WriteAllText($metaFile, (($metaLines -join "`n") + "`n"), $utf8NoBom)

        if ($mode -eq 'bg') {
            [IO.File]::WriteAllBytes($logFile, [byte[]]@())
        } else {
            [IO.File]::WriteAllBytes($outFile, [byte[]]@())
            [IO.File]::WriteAllBytes($errFile, [byte[]]@())
        }

        $cwdWinB64 = [Convert]::ToBase64String($utf8NoBom.GetBytes($cwdWin))
        $psExe     = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
        $selfPath  = $PSCommandPath
        $cmdLine   = "`"$psExe`" -NoProfile -NonInteractive -ExecutionPolicy Bypass -OutputFormat Text -WindowStyle Hidden -File `"$selfPath`" _worker `"$Name`" `"$mode`" `"$cwdWinB64`" `"$pipeArg`""

        # 通过 WMI 创建独立于 sshd 会话的后台进程（SSH 超时或断开后任务依然继续运行）；WMI 不可用时退回 Start-Process
        $spawnedPid = 0
        try {
            $wmi = Invoke-CimMethod -ClassName Win32_Process -MethodName Create -Arguments @{
                CommandLine      = $cmdLine
                CurrentDirectory = $cwdWin
            } -ErrorAction Stop
            if ($wmi.ReturnValue -eq 0 -and $wmi.ProcessId) { $spawnedPid = [int]$wmi.ProcessId }
        } catch { }
        if ($spawnedPid -le 0) {
            try {
                $sp = Start-Process -FilePath $psExe -ArgumentList @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-OutputFormat', 'Text', '-WindowStyle', 'Hidden', '-File', $selfPath, '_worker', $Name, $mode, $cwdWinB64, $pipeArg) -WorkingDirectory $cwdWin -PassThru -ErrorAction Stop
                $spawnedPid = $sp.Id
            } catch {
                Drop-Job $Name
                [Console]::Error.WriteLine("无法启动宿主机任务进程：$($_.Exception.Message)")
                exit 5
            }
        }
        if (-not (Test-Path -LiteralPath $pidFile)) {
            $spObj = Get-Process -Id $spawnedPid -ErrorAction SilentlyContinue
            $tks = if ($spObj) { $spObj.StartTime.Ticks } else { 0 }
            [IO.File]::WriteAllText($pidFile, "$spawnedPid|$tks", $utf8NoBom)
        }

        if ($mode -eq 'bg') {
            Write-Output "已在宿主机后台启动：${Name}（工作目录 ${cwd}）"
            Write-Output "查看日志：hostrun --log $Name    等待结束：hostrun --wait $Name"
            exit 0
        }

        $stdinPs = $null
        if ($useStdin) {
            $feedCode = {
                param([string]$pName)
                $cli = $null
                try {
                    $cli = New-Object IO.Pipes.NamedPipeClientStream('.', $pName, [IO.Pipes.PipeDirection]::Out)
                    $cli.Connect(5000)
                    while ($true) {
                        $line = [Console]::In.ReadLine()
                        if ($null -eq $line -or $line -eq '__EOF__') { break }
                        if ($line.Length -gt 0) {
                            $bytes = [Convert]::FromBase64String($line)
                            $cli.Write($bytes, 0, $bytes.Length)
                            $cli.Flush()
                        }
                    }
                } catch { } finally {
                    if ($cli) { try { $cli.Dispose() } catch { } }
                }
            }
            $stdinPs = [PowerShell]::Create().AddScript($feedCode).AddArgument($pipeArg)
            $null = $stdinPs.BeginInvoke()
        }

        $rc = Follow-Job $Name 0
        if ($stdinPs) { try { $stdinPs.Stop(); $stdinPs.Dispose() } catch { } }
        exit $rc
    }

    'attach' {
        if (-not (Test-JobKnown $Name)) { [Console]::Error.WriteLine("没有这个任务：$Name"); exit 1 }
        $lim = 0; [void][int]::TryParse($Arg3, [ref]$lim)
        $rc = Follow-Job $Name $lim
        if ($rc -eq 124) {
            [Console]::Error.WriteLine("任务还在运行：${Name}（已等待 ${lim} 秒）。再次 --attach 会从头输出；只看最新内容用 --log。")
        }
        exit $rc
    }

    'wait' {
        if (-not (Test-JobKnown $Name)) { [Console]::Error.WriteLine("没有这个任务：$Name"); exit 1 }
        $lim = 0; [void][int]::TryParse($Arg3, [ref]$lim)
        $sw = [Diagnostics.Stopwatch]::StartNew()
        while ((Test-JobRunning $Name) -and -not (Test-Path -LiteralPath (Join-Path $J "$Name.exit"))) {
            if ($lim -gt 0 -and $sw.Elapsed.TotalSeconds -ge $lim) {
                [Console]::Error.WriteLine("任务还在运行：${Name}（已等待 $lim 秒）")
                exit 124
            }
            Start-Sleep -Seconds 1
        }
        Show-Tail $Name 30
        exit (Get-JobCode $Name)
    }

    'log' {
        if (-not (Test-JobKnown $Name)) { [Console]::Error.WriteLine("没有这个任务：$Name"); exit 1 }
        $lines = 100; [void][int]::TryParse($Arg3, [ref]$lines)
        if ($Arg4 -eq '1') {
            Show-Tail $Name $lines
            $null = Follow-Job $Name 0
            exit 0
        }
        Show-Tail $Name $lines
        exit 0
    }

    'kill' {
        if ((Test-JobRunning $Name) -or (Stop-JobTree $Name)) {
            [void](Stop-JobTree $Name)
            if (-not (Test-Path -LiteralPath (Join-Path $J "$Name.exit"))) {
                [IO.File]::WriteAllText((Join-Path $J "$Name.exit"), "143`n", $utf8NoBom)
            }
            Write-Output "已结束：$Name"
            exit 0
        } else {
            [Console]::Error.WriteLine("没有在运行的任务：$Name")
            exit 1
        }
    }

    'ls' {
        Write-Output '运行中的任务：'
        $metas = @(Get-ChildItem -LiteralPath $J -Filter '*.meta' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)
        $n = 0
        foreach ($f in $metas) {
            $s = [IO.Path]::GetFileNameWithoutExtension($f.Name)
            if (-not (Test-JobRunning $s)) { continue }
            $n++
            Write-Output "  $s    开始于 $(Get-JobMeta $s 'start')    来自 $(Get-JobMeta $s 'vm')"
            Write-Output "      目录 $(Get-JobMeta $s 'cwd')"
            Write-Output "      命令 $(Get-JobMeta $s 'cmd')"
        }
        if ($n -eq 0) { Write-Output '  （无）' }

        Write-Output '最近结束的任务：'
        $n = 0; $nfg = 0
        foreach ($f in ($metas | Select-Object -First 60)) {
            $s = [IO.Path]::GetFileNameWithoutExtension($f.Name)
            if (Test-JobRunning $s) { continue }
            if ($s.StartsWith('fg-')) { $nfg++; if ($nfg -gt 3) { continue } }
            $n++; if ($n -gt 13) { break }
            $ef = Join-Path $J "$s.exit"
            $st = if (Test-Path -LiteralPath $ef) { "退出码 $(Get-JobCode $s)" } else { '被结束或中断' }
            Write-Output "  $s    $st    命令 $(Get-JobMeta $s 'cmd')"
        }
        if ($n -eq 0) { Write-Output '  （无）' }
        exit 0
    }

    'clean' {
        $n = 0
        $seen = @{}
        Get-ChildItem -LiteralPath $J -ErrorAction SilentlyContinue | ForEach-Object {
            $s = ($_.Name -split '\.')[0]
            if (-not $s -or $seen.ContainsKey($s)) { return }
            $seen[$s] = $true
            if (Test-JobRunning $s) { return }
            Drop-Job $s
            $n++
        }
        Write-Output "已清理 $n 个任务的日志"
        exit 0
    }

    'has_cmd' {
        Refresh-HostPath
        $tool = Dec $Arg3
        if ($tool -and (Get-Command $tool -ErrorAction SilentlyContinue)) { exit 0 } else { exit 1 }
    }

    'manifest_cat' {
        New-Item -ItemType Directory -Force -Path $ConfDir | Out-Null
        if (-not (Test-Path -LiteralPath $ManifestFile)) {
            [IO.File]::WriteAllText($ManifestFile, '', $utf8NoBom)
        }
        $txt = [IO.File]::ReadAllText($ManifestFile, $utf8NoBom)
        if ($txt) { [Console]::Out.Write($txt) }
        exit 0
    }

    'manifest_set' {
        $kind = Dec $Arg3
        $item = Dec $Arg4
        $extraPath = Dec $Arg5
        New-Item -ItemType Directory -Force -Path $ConfDir | Out-Null
        $lines = New-Object System.Collections.Generic.List[string]
        if (Test-Path -LiteralPath $ManifestFile) {
            foreach ($l in [IO.File]::ReadAllLines($ManifestFile, $utf8NoBom)) {
                $t = $l.Trim()
                if (-not $t) { continue }
                $sp = $t -split ' '
                if ($sp.Count -ge 2 -and $sp[0] -eq $kind -and $sp[1] -eq $item) { continue }
                $lines.Add($l)
            }
        }
        $newLine = if ($extraPath) { "$kind $item $extraPath" } else { "$kind $item" }
        $lines.Add($newLine)
        [IO.File]::WriteAllText($ManifestFile, (($lines -join "`n") + "`n"), $utf8NoBom)
        exit 0
    }

    'manifest_del' {
        $kind = Dec $Arg3
        $item = Dec $Arg4
        if (Test-Path -LiteralPath $ManifestFile) {
            $lines = New-Object System.Collections.Generic.List[string]
            foreach ($l in [IO.File]::ReadAllLines($ManifestFile, $utf8NoBom)) {
                $t = $l.Trim()
                if (-not $t) { continue }
                $sp = $t -split ' '
                if ($sp.Count -ge 2 -and $sp[0] -eq $kind -and $sp[1] -eq $item) { continue }
                $lines.Add($l)
            }
            $out = if ($lines.Count -gt 0) { ($lines -join "`n") + "`n" } else { '' }
            [IO.File]::WriteAllText($ManifestFile, $out, $utf8NoBom)
        }
        exit 0
    }

    'heal_list' {
        $dirsRaw = Dec $Arg3
        foreach ($d in ($dirsRaw -split "`n")) {
            $t = $d.Trim()
            if (-not $t) { continue }
            $winDir = $t -replace '/', '\'
            if ($winDir -match '^[A-Za-z]:$') { $winDir = "$winDir\" }
            if (-not (Test-Path -LiteralPath $winDir -PathType Container)) { continue }
            Write-Output "D $t"
            Get-ChildItem -LiteralPath $winDir -Force -ErrorAction SilentlyContinue |
                Where-Object { $_.Name -notin @('$RECYCLE.BIN', 'System Volume Information', 'desktop.ini') } |
                Select-Object -First 500 |
                ForEach-Object { Write-Output "N $($_.Name)" }
        }
        exit 0
    }

    'heal_touch' {
        $dirsRaw = Dec $Arg3
        $created = @()
        foreach ($d in ($dirsRaw -split "`n")) {
            $t = $d.Trim()
            if (-not $t) { continue }
            $winDir = $t -replace '/', '\'
            if ($winDir -match '^[A-Za-z]:$') { $winDir = "$winDir\" }
            if (Test-Path -LiteralPath $winDir -PathType Container) {
                $tmp = Join-Path $winDir ".hostrun-refresh-$PID"
                try { New-Item -ItemType Directory -Force -Path $tmp -ErrorAction Stop | Out-Null; $created += $tmp } catch { }
            }
        }
        if ($created.Count -gt 0) {
            Start-Sleep -Seconds 1
            foreach ($tmp in $created) { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
        }
        exit 0
    }

    'refresh_one' {
        $hp = Dec $Arg3
        $winP = $hp -replace '/', '\'
        if ($winP -match '^[A-Za-z]:$') { $winP = "$winP\" }
        if (Test-Path -LiteralPath $winP) { Write-Output 'exists' } else { Write-Output 'missing' }
        $cur = $winP
        while ($cur -and -not (Test-Path -LiteralPath $cur -PathType Container)) {
            $parent = Split-Path -Parent $cur
            if ($parent -eq $cur) { break }
            $cur = $parent
        }
        foreach ($d in @($cur, (Split-Path -Parent $cur))) {
            if ($d -and (Test-Path -LiteralPath $d -PathType Container)) {
                $tmp = Join-Path $d ".hostrun-refresh-$PID"
                try {
                    New-Item -ItemType Directory -Force -Path $tmp -ErrorAction Stop | Out-Null
                    Start-Sleep -Milliseconds 600
                    Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
                } catch { }
            }
        }
        exit 0
    }

    default {
        [Console]::Error.WriteLine("未知动作：$Action")
        exit 2
    }
}
