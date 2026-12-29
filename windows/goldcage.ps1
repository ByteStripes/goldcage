# GoldCage Windows 控制脚本（由 start.bat / config.bat / rebuild.bat / hostrun.bat 调用）
#   -Action start  ：选择个人桌面、访客桌面或同时启动。也可用 -Desktop 直接指定。
#   -Action config ：重新设置数据目录与宿主机共享目录 / hostrun 开关，然后重启
#   -Action rebuild：拉取最新的基础镜像并重建桌面镜像，然后重启（由 rebuild.bat 调用）
#   -Action hostrun：一键开启/修复 Windows OpenSSH Server、授权容器公钥并刷新 hostrun（由 hostrun.bat 调用）
#   修订：qGfMmHo-LjKCFXmV22SXjxnX
param(
    [ValidateSet('start', 'new-instance', 'config', 'rebuild', 'hostrun', 'claude', 'shell', 'stop', 'check')][string]$Action = 'start',
    [ValidateSet('menu','personal','guest','both','stopGuest','panel')][string]$Desktop = 'menu',
    [string]$Instance = '',
    [switch]$Auto,
    [string]$Proxy = '',
    [string]$Node = '',
    [string]$SubNode = '',
    [switch]$PureIsolation,
    [Parameter(ValueFromRemainingArguments = $true)][string[]]$PassArgs = @()
)

# The original launcher owns the two persistent desktops. Commands with an
# explicit instance or outlet use the upstream multi-instance implementation.
$manager = Join-Path $PSScriptRoot 'GoldCage.Instances.ps1'
$renderer = Join-Path $PSScriptRoot '../proxy/render-singbox.ps1'
if ($Instance -or $Auto -or $Proxy -or $Node -or $SubNode -or $PureIsolation -or
    $Action -in 'new-instance','claude','shell','stop','check' -or
    ($Action -eq 'config' -and (Test-Path -LiteralPath $renderer -PathType Leaf))) {
    if ($Desktop -notin 'menu','personal') { throw '多实例命令不适用于访客桌面。' }
    $forward = @{}
    foreach ($key in $PSBoundParameters.Keys) {
        if ($key -ne 'Desktop') { $forward[$key] = $PSBoundParameters[$key] }
    }
    & $manager @forward
    exit $LASTEXITCODE
}

$ErrorActionPreference = 'Continue'
$PSNativeCommandUseErrorActionPreference = $false
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$Root = Split-Path -Parent $PSScriptRoot
Set-Location -LiteralPath $Root -ErrorAction Stop
$EnvFile = Join-Path $Root '.env'

function Fail($msg) {
    Write-Host ""
    Write-Host "✗ $msg" -ForegroundColor Red
    exit 1
}

# ---------- .env 读写（保持 UTF-8 无 BOM、LF 换行，docker compose 才能正确读取）----------
function Get-EnvLines { return @(Get-Content -LiteralPath $EnvFile -Encoding UTF8) }

function Get-EnvValue([string]$Key) {
    $line = Get-EnvLines | Where-Object { $_ -match "^$Key=" } | Select-Object -Last 1
    if ($null -eq $line) { return $null }          # 没有配置过
    return $line.Substring($Key.Length + 1)        # 可能是空字符串
}

function Set-EnvValue([string]$Key, [string]$Value) {
    $lines = [System.Collections.Generic.List[string]]::new()
    foreach ($l in Get-EnvLines) { $lines.Add($l) }
    $done = $false
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if (-not $done -and $lines[$i] -match "^#?$Key=") { $lines[$i] = "$Key=$Value"; $done = $true }
    }
    if (-not $done) { $lines.Add("$Key=$Value") }
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [IO.File]::WriteAllText($EnvFile, (($lines -join "`n") + "`n"), $utf8NoBom)
}

# ---------- 目录询问 ----------
function Clean-Path([string]$p) {
    $p = $p.Trim().Trim('"').Trim("'").Trim()
    $p = $p -replace '\\', '/'
    if ($p.Length -gt 3) { $p = $p.TrimEnd('/') }
    return $p
}

function Ask-Dir([string]$Key, [string]$Desc, [string]$Default, [bool]$AllowEmpty, [bool]$Force, [string[]]$Note = @(), [bool]$WarnUser = $true) {
    $cur = Get-EnvValue $Key
    $curExists = ($cur) -and (Test-Path -LiteralPath $cur -PathType Container)
    $curIsInternal = ($null -ne $cur) -and ($cur -eq '') -and $AllowEmpty

    if (-not $Force) {
        if ($curExists -or $curIsInternal) { return }
    }

    $keep = $Default
    if ($curExists) { $keep = $cur }
    elseif ($curIsInternal) { $keep = '-' }

    # 需要提问时才显示说明（已经设置过就直接返回，不打印）
    foreach ($line in $Note) { Write-Host "  $line" -ForegroundColor DarkGray }
    while ($true) {
        Write-Host ""
        Write-Host "【$Desc】" -ForegroundColor Cyan
        if ($keep -eq '-') { Write-Host "  直接回车使用：不挂载真机目录（使用容器内部存储或空占位）" } else { Write-Host "  直接回车使用：$keep" }
        if ($AllowEmpty) { Write-Host "  输入 - 表示不放在真机" }
        Write-Host "  也可以把文件夹直接拖进这个窗口"
        $ans = Clean-Path (Read-Host "  请输入目录路径")
        if ($ans -eq '') { $ans = $keep }

        if ($ans -eq '-' -and $AllowEmpty) {
            Set-EnvValue $Key ''
            Write-Host "  已设置：不挂载真机目录" -ForegroundColor Green
            return
        }
        if ($ans -notmatch '^[A-Za-z]:/.+') {
            Write-Host "  ✗ 请输入完整路径，例如 D:/code（不能直接用盘符根目录）" -ForegroundColor Yellow
            continue
        }
        if ($WarnUser) {
            $user = $env:USERNAME
            $profileDir = ($env:USERPROFILE -replace '\\', '/')
            if (($ans -like "$profileDir*") -or ($user -and $ans -match "/$([regex]::Escape($user))(/|$)")) {
                Write-Host "  ⚠ 这个路径里含有本机用户名（$user），容器里能看到挂载路径，用户名会因此暴露。" -ForegroundColor Yellow
                $yn = Read-Host "  仍然使用？(y/N)"
                if ($yn -notmatch '^[yY]') { continue }
            }
        }
        try {
            New-Item -ItemType Directory -Force -Path $ans -ErrorAction Stop | Out-Null
        } catch {
            Write-Host "  ✗ 无法创建这个目录，请换一个" -ForegroundColor Yellow
            continue
        }
        Set-EnvValue $Key $ans
        Write-Host "  已设置：$ans" -ForegroundColor Green
        return
    }
}

function Setup-HostrunDirs([bool]$Force) {
    $hr = Get-EnvValue 'HOSTRUN_ENABLED'
    $curCode = Get-EnvValue 'CODE_DIR'
    $curSkills = Get-EnvValue 'SKILLS_DIR'

    if (-not $Force) {
        if ($hr -eq '0') { return }
        if ($curCode -and (Test-Path -LiteralPath $curCode -PathType Container) -and
            $curSkills -and (Test-Path -LiteralPath $curSkills -PathType Container)) {
            if (-not $hr) { Set-EnvValue 'HOSTRUN_ENABLED' '1' }
            return
        }
    }

    Write-Host ""
    Write-Host "【宿主机算力与目录互通（hostrun，Windows 测试版，默认开启）】" -ForegroundColor Cyan
    Write-Host '  请将项目放在共享目录之外（如 D:\docker\goldcage），否则自动升级会因目录重叠而停止。'
    Write-Host '  开启后将共享桌面、下载、代码和技能目录，可能请求管理员权限来设置 OpenSSH 和防火墙。'
    Write-Host '  容器可以通过免密 SSH 用你的账户在 Windows 上执行命令。' -ForegroundColor Yellow
    do {
        $ans = Read-Host '  开启宿主机互通？[Y/n] 回车按原默认开启，输入 n 仅使用容器'
        if ($null -eq $ans) { Fail '首次使用需要确认宿主机互通设置。' }
        $ans = $ans.Trim()
    } until ($ans -match '^(y|yes|n|no)?$')
    if ($ans -match '^[nN]') {
        Set-EnvValue 'HOSTRUN_ENABLED' '0'
        Set-EnvValue 'SKILLS_DIR' ''
        Set-EnvValue 'DESKTOP_DIR' ''
        Set-EnvValue 'DOWNLOADS_DIR' ''
        Set-EnvValue 'CODE_DIR' ''
        Write-Host "  已设为：纯隔离模式（不挂载真机工作目录、不开启 SSH 互通）" -ForegroundColor Yellow
        return
    }

    Set-EnvValue 'HOSTRUN_ENABLED' '1'
    $profileNorm = ($env:USERPROFILE -replace '\\', '/').TrimEnd('/')
    $defSkills = if ($curSkills) { $curSkills } else { "$profileNorm/.agents/skills" }
    New-Item -ItemType Directory -Force -Path $defSkills -ErrorAction SilentlyContinue | Out-Null
    Set-EnvValue 'SKILLS_DIR' $defSkills

    $curDesk = Get-EnvValue 'DESKTOP_DIR'
    if (-not $curDesk) {
        $deskRaw = [Environment]::GetFolderPath('Desktop')
        if ($deskRaw -and (Test-Path -LiteralPath $deskRaw -PathType Container)) {
            Set-EnvValue 'DESKTOP_DIR' (($deskRaw -replace '\\', '/').TrimEnd('/'))
        }
    }
    $curDl = Get-EnvValue 'DOWNLOADS_DIR'
    if (-not $curDl) {
        $dlRaw = Join-Path $env:USERPROFILE 'Downloads'
        if (Test-Path -LiteralPath $dlRaw -PathType Container) {
            Set-EnvValue 'DOWNLOADS_DIR' (($dlRaw -replace '\\', '/').TrimEnd('/'))
        }
    }

    $defCode = if ($curCode) { $curCode } elseif (Test-Path -LiteralPath 'D:\') { 'D:/code' } else { "$profileNorm/code" }
    $codeNote = @('提示：如果电脑有 D 盘等非系统盘，把代码目录放在独立盘上更整洁（如 D:/code）。')
    if (-not $Force -and -not $curCode -and $Action -eq 'start') {
        try {
            [void][IO.Directory]::CreateDirectory($defCode)
            Set-EnvValue 'CODE_DIR' $defCode
        } catch { Write-Host '无法创建默认工作目录，请选择可写目录。' }
    }
    Ask-Dir 'CODE_DIR' '宿主机代码工作目录（容器内挂载为 /workspace/code，供 Claude 与 hostrun 直接读写编译）' $defCode $true $Force $codeNote $false

    Write-Host "  ✓ 共享目录映射已就绪：" -ForegroundColor Green
    Write-Host "    /skills              ⇔ $(Get-EnvValue 'SKILLS_DIR')"
    if (Get-EnvValue 'DESKTOP_DIR')   { Write-Host "    /workspace/Desktop   ⇔ $(Get-EnvValue 'DESKTOP_DIR')" }
    if (Get-EnvValue 'DOWNLOADS_DIR') { Write-Host "    /workspace/Downloads ⇔ $(Get-EnvValue 'DOWNLOADS_DIR')" }
    if (Get-EnvValue 'CODE_DIR')      { Write-Host "    /workspace/code      ⇔ $(Get-EnvValue 'CODE_DIR')" }
}

function Setup-Dirs([bool]$Force) {
    $note = @(
        '说明：Windows 上把用户数据放在真机文件夹，可能出现 SSH 私钥权限报错、Chrome 偶尔变慢；',
        '      放在 Docker 内部存储最稳定（会占用 Docker 虚拟磁盘 1-2 GB）。'
    )
    $hrCur = Get-EnvValue 'HOSTRUN_ENABLED'
    $warnData = ($hrCur -eq '0')
    Ask-Dir 'DATA_DIR' '用户数据目录（Chrome 资料、Claude 登录状态，建议直接回车放 Docker 内部存储）' '-' $true $Force $note $warnData
    Setup-HostrunDirs $Force
}

function Test-PortLocal([int]$Port) {
    $c = New-Object Net.Sockets.TcpClient
    try { return ($c.ConnectAsync('127.0.0.1', $Port).Wait(1200) -and $c.Connected) } catch { return $false } finally { $c.Close() }
}

function Add-KeyLine([string]$Path, [string]$KeyLine) {
    $utf8NoBom = New-Object Text.UTF8Encoding($false)
    $dir = Split-Path -Parent $Path
    if ($dir -and -not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
    }
    $existing = @()
    if (Test-Path -LiteralPath $Path) {
        $existing = @([IO.File]::ReadAllLines($Path, $utf8NoBom))
    }
    foreach ($l in $existing) {
        if ($l.Trim() -eq $KeyLine.Trim()) { return $false }
    }
    $list = New-Object System.Collections.Generic.List[string]
    foreach ($l in $existing) { if ($l.Trim() -ne '') { $list.Add($l) } }
    $list.Add($KeyLine.Trim())
    [IO.File]::WriteAllText($Path, (($list -join "`n") + "`n"), $utf8NoBom)
    return $true
}

# 自动启用 Windows OpenSSH Server、配置防火墙与 administrators_authorized_keys 权限，并在容器内跑通 box-hostrun-setup
function Ensure-Hostrun([bool]$Force) {
    $hr = Get-EnvValue 'HOSTRUN_ENABLED'
    if ($hr -eq '0' -and -not $Force) { return }

    # 快速检查：已经打通时直接跳过，不弹 UAC
    if (-not $Force -and (Test-PortLocal 22)) {
        docker compose exec -T -u abc desktop test -f /config/.config/claude-vm-hostrun/env *> $null
        if ($LASTEXITCODE -eq 0) {
            docker compose exec -T -u abc desktop ssh -n -o BatchMode=yes -o ConnectTimeout=3 host "echo ok" *> $null
            if ($LASTEXITCODE -eq 0) {
                Write-Host "  ✓ 宿主机 SSH 互通（hostrun）已就绪" -ForegroundColor Green
                return
            }
        }
    }

    Write-Host "正在自动打通 Windows 宿主机 SSH 互通（hostrun）..." -ForegroundColor Cyan
    for ($i = 0; $i -lt 30; $i++) {
        docker compose exec -T desktop id abc *> $null
        if ($LASTEXITCODE -eq 0) { break }
        Start-Sleep -Seconds 1
    }

    $pubLines = @(docker compose exec -T -u abc desktop /usr/local/bin/box-hostrun-setup --print-pubkey 2>$null)
    $pub = ($pubLines | Select-Object -Last 1)
    if ($pub) { $pub = $pub.Trim() }
    if (-not $pub -or $pub -notmatch '^ssh-') {
        Write-Host "  ! 未能读取容器 SSH 公钥，稍后可双击 windows\hostrun.bat 重试" -ForegroundColor Yellow
        return
    }

    # 1) 写入普通用户的 ~/.ssh/authorized_keys
    $userAk = Join-Path $env:USERPROFILE '.ssh\authorized_keys'
    try { [void](Add-KeyLine $userAk $pub) } catch { }

    # 2) 检测是否需要提权开启 sshd / 防火墙 / administrators_authorized_keys（Windows 管理员组用户必须走 ProgramData）
    $needElev = -not (Test-PortLocal 22)
    if (-not $needElev) {
        $probeTarget = "$($env:USERNAME)@host.docker.internal"
        docker compose exec -T -u abc desktop ssh -n -o BatchMode=yes -o StrictHostKeyChecking=accept-new -o ConnectTimeout=4 -i /config/.ssh/id_host $probeTarget "echo ok" *> $null
        if ($LASTEXITCODE -ne 0) { $needElev = $true }
    }

    if ($needElev) {
        $statusFile = Join-Path $env:TEMP "goldcage-sshd-status-$PID.txt"
        $elevScript = Join-Path $env:TEMP "goldcage-sshd-setup-$PID.ps1"
        Remove-Item -LiteralPath $statusFile, $elevScript -Force -ErrorAction SilentlyContinue
        $qPub = $pub.Replace("'", "''")
        $qStatus = $statusFile.Replace("'", "''")

        $elevCode = @"
`$ErrorActionPreference = 'Continue'
`$utf8NoBom = New-Object Text.UTF8Encoding(`$false)
`$pubKey = '$qPub'
`$stFile = '$qStatus'

function Write-St([string]`$s) { [IO.File]::WriteAllText(`$stFile, `$s, `$utf8NoBom) }

try {
    `$svc = Get-Service -Name sshd -ErrorAction SilentlyContinue
    if (-not `$svc) {
        Write-Host '正在安装 Windows 自带 OpenSSH Server 组件（首次需要 20-60 秒，请稍候）...' -ForegroundColor Cyan
        Add-WindowsCapability -Online -Name 'OpenSSH.Server~~~~0.0.1.0' -ErrorAction SilentlyContinue | Out-Null
        `$svc = Get-Service -Name sshd -ErrorAction SilentlyContinue
    }
    if (-not `$svc) {
        & "`$env:SystemRoot\System32\dism.exe" /Online /Add-Capability /CapabilityName:OpenSSH.Server~~~~0.0.1.0 /NoRestart *> `$null
        `$svc = Get-Service -Name sshd -ErrorAction SilentlyContinue
    }
    if (-not `$svc -and (Get-Command winget.exe -ErrorAction SilentlyContinue)) {
        Write-Host '正在通过 winget 安装 Microsoft OpenSSH...' -ForegroundColor Cyan
        & winget.exe install --id Microsoft.OpenSSH.Preview -e --accept-package-agreements --accept-source-agreements *> `$null
        `$svc = Get-Service -Name sshd -ErrorAction SilentlyContinue
    }
    if (-not `$svc) {
        Write-St 'NO_SSHD:系统未找到 OpenSSH Server 组件，请在「设置 → 系统 → 可选功能」中添加 OpenSSH 服务器后重试'
        exit 1
    }

    Set-Service -Name sshd -StartupType Automatic -ErrorAction Stop
    if (`$svc.Status -ne 'Running') { Start-Service -Name sshd -ErrorAction Stop }

    # 放行防火墙 TCP 22 端口（供本机 Docker 容器连接 host.docker.internal:22）
    `$fw = Get-NetFirewallRule -Name 'OpenSSH-Server-In-TCP' -ErrorAction SilentlyContinue
    if (`$fw) {
        Enable-NetFirewallRule -Name 'OpenSSH-Server-In-TCP' -ErrorAction SilentlyContinue | Out-Null
    }
    `$gcFw = Get-NetFirewallRule -Name 'GoldCage-OpenSSH-In-TCP' -ErrorAction SilentlyContinue
    if (-not `$gcFw) {
        New-NetFirewallRule -Name 'GoldCage-OpenSSH-In-TCP' -DisplayName 'GoldCage OpenSSH Server (sshd)' -Enabled True -Direction Inbound -Protocol TCP -Action Allow -LocalPort 22 -ErrorAction SilentlyContinue | Out-Null
    } else {
        Enable-NetFirewallRule -Name 'GoldCage-OpenSSH-In-TCP' -ErrorAction SilentlyContinue | Out-Null
    }

    # Windows 默认 sshd_config 对管理员组用户强制读取 C:\ProgramData\ssh\administrators_authorized_keys，
    # 且 ACL 必须严格仅允许 SYSTEM (*S-1-5-18) 与 Administrators (*S-1-5-32-544) 访问（用 SID 兼容所有语言系统）
    `$sshDir = Join-Path `$env:ProgramData 'ssh'
    New-Item -ItemType Directory -Force -Path `$sshDir | Out-Null
    `$admAk = Join-Path `$sshDir 'administrators_authorized_keys'
    `$lines = New-Object System.Collections.Generic.List[string]
    `$found = `$false
    if (Test-Path -LiteralPath `$admAk) {
        foreach (`$l in [IO.File]::ReadAllLines(`$admAk, `$utf8NoBom)) {
            if (`$l.Trim() -eq `$pubKey.Trim()) { `$found = `$true }
            if (`$l.Trim() -ne '') { `$lines.Add(`$l) }
        }
    }
    if (-not `$found) { `$lines.Add(`$pubKey.Trim()) }
    [IO.File]::WriteAllText(`$admAk, ((`$lines -join "`n") + "`n"), `$utf8NoBom)
    & "`$env:SystemRoot\System32\icacls.exe" `$admAk /inheritance:r /grant '*S-1-5-18:F' /grant '*S-1-5-32-544:F' *> `$null

    Write-St 'OK'
    exit 0
} catch {
    Write-St ("ERR:" + `$_.Exception.Message)
    exit 1
}
"@
        [IO.File]::WriteAllText($elevScript, $elevCode, (New-Object Text.UTF8Encoding($true)))

        $isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
        $psExe = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
        if ($isAdmin) {
            & $psExe -NoProfile -ExecutionPolicy Bypass -File $elevScript
        } else {
            Write-Host "  请在弹出的 Windows 管理员授权框中点击「是」，以自动开启本机 OpenSSH 服务与容器免密登录..." -ForegroundColor Yellow
            try {
                Start-Process -FilePath $psExe -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $elevScript) -Verb RunAs -Wait -ErrorAction Stop
            } catch {
                Remove-Item -LiteralPath $elevScript, $statusFile -Force -ErrorAction SilentlyContinue
                Write-Host "  ! 未授予管理员权限，暂未开启宿主机 SSH 互通（桌面仍可正常使用；需要时双击 windows\hostrun.bat 即可开启）。" -ForegroundColor Yellow
                return
            }
        }

        $st = if (Test-Path -LiteralPath $statusFile) { ([IO.File]::ReadAllText($statusFile)).Trim() } else { '' }
        Remove-Item -LiteralPath $elevScript, $statusFile -Force -ErrorAction SilentlyContinue
        if ($st -ne 'OK') {
            Write-Host "  ! Windows OpenSSH 自动配置未完成：$st" -ForegroundColor Yellow
            Write-Host "    排查后可双击 windows\hostrun.bat 重新打通。" -ForegroundColor Yellow
            return
        }
        Write-Host "  ✓ Windows OpenSSH 服务与容器公钥授权已完成" -ForegroundColor Green
    }

    $mapArgs = @()
    $d = Get-EnvValue 'SKILLS_DIR';    if ($d) { $mapArgs += @('--map', "/skills=$d") }
    $d = Get-EnvValue 'DESKTOP_DIR';   if ($d) { $mapArgs += @('--map', "/workspace/Desktop=$d") }
    $d = Get-EnvValue 'DOWNLOADS_DIR'; if ($d) { $mapArgs += @('--map', "/workspace/Downloads=$d") }
    $d = Get-EnvValue 'CODE_DIR';      if ($d) { $mapArgs += @('--map', "/workspace/code=$d") }

    & docker compose exec -T -u abc desktop /usr/local/bin/box-hostrun-setup --host-user $env:USERNAME @mapArgs
    if ($LASTEXITCODE -eq 0) {
        if ($hr -eq '0') { Set-EnvValue 'HOSTRUN_ENABLED' '1' }
    } else {
        Write-Host "  ! hostrun 容器侧自检未通过，可根据上方提示排查后双击 windows\hostrun.bat 重试" -ForegroundColor Yellow
    }
}

# 浏览器会沿用上次保存的窗口大小，--start-maximized 只在第一次生效，所以打开后自己把窗口最大化。
# 要在页面连上桌面之前就最大化：连上之后再改大小，桌面背景有时不会重画新出来的区域（留黑边）。
# 只认 Chrome / Edge 进程里新出现的可见窗口，不会动到别的程序
function Add-GcWin {
    if ('GcWin' -as [type]) { return }
    Add-Type -TypeDefinition @"
using System; using System.Text; using System.Collections.Generic; using System.Runtime.InteropServices;
public static class GcWin {
    delegate bool EnumProc(IntPtr h, IntPtr l);
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc f, IntPtr l);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] static extern int GetWindowTextLength(IntPtr h);
    [DllImport("user32.dll")] static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int n);
    public static IntPtr[] List(uint[] pids) {
        var r = new List<IntPtr>();
        EnumWindows((h, l) => {
            if (!IsWindowVisible(h) || GetWindowTextLength(h) == 0) return true;
            uint pid; GetWindowThreadProcessId(h, out pid);
            if (Array.IndexOf(pids, pid) >= 0) r.Add(h);
            return true;
        }, IntPtr.Zero);
        return r.ToArray();
    }
    public static string Title(IntPtr h) { var sb = new StringBuilder(256); GetWindowText(h, sb, 256); return sb.ToString(); }
}
"@
}

function Get-BrowserWindows {
    $pids = [uint32[]]@(Get-Process chrome, msedge -ErrorAction SilentlyContinue | ForEach-Object { $_.Id })
    return @([GcWin]::List($pids))
}

function Open-AppWindow([string]$Browser, [string]$Url, [string]$Title) {
    $before = @()
    try { Add-GcWin; $before = Get-BrowserWindows } catch { }
    Start-Process -FilePath $Browser -ArgumentList "--app=$Url", '--start-maximized'
    try {
        # 每 0.1 秒找一次新窗口；10 秒后还没找到，就按页面标题找（新数据卷第一次启动时标题最多要等 60 秒）
        for ($i = 0; $i -lt 600; $i++) {
            $wins = Get-BrowserWindows
            $hit = $wins | Where-Object { $before -notcontains $_ } | Select-Object -First 1
            if (-not $hit -and $i -ge 100) { $hit = $wins | Where-Object { [GcWin]::Title($_) -eq $Title } | Select-Object -First 1 }
            if ($hit) { [void][GcWin]::ShowWindow($hit, 3); return }
            Start-Sleep -Milliseconds 100
        }
    } catch { }
}

# Chrome 优先，其次 Edge（Windows 10/11 自带）；都没有时返回空
function Get-Browser {
    return @(
        (Join-Path $env:ProgramFiles 'Google\Chrome\Application\chrome.exe'),
        (Join-Path ${env:ProgramFiles(x86)} 'Google\Chrome\Application\chrome.exe'),
        (Join-Path $env:LOCALAPPDATA 'Google\Chrome\Application\chrome.exe'),
        (Join-Path ${env:ProgramFiles(x86)} 'Microsoft\Edge\Application\msedge.exe'),
        (Join-Path $env:ProgramFiles 'Microsoft\Edge\Application\msedge.exe')
    ) | Where-Object { $_ -and (Test-Path -LiteralPath $_) } | Select-Object -First 1
}

function Test-AuthorMode {
    $k = Get-EnvValue 'LICENSE_KEY'
    if (-not $k) { return $false }
    $kh = -join ([Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes($k)) | ForEach-Object { $_.ToString('x2') })
    return ($kh -eq '2f1792f6f93acdbae1c68d219296b179a6f3851d2bb3b49c6e14f055606a66d7')
}

# 和 Mac 版一样用独立的应用窗口打开，并且最大化（桌面分辨率跟着窗口走）：优先 Chrome，其次 Edge（Windows 10/11 自带），都没有时用默认浏览器
function Open-Desktop([string]$url) {
    $browser = Get-Browser
    if ($browser) {
        $title = Get-EnvValue 'UI_TITLE'; if (-not $title) { $title = 'Desktop' }
        Open-AppWindow $browser $url $title
    } else { Start-Process $url }
}

# Shortcut invokes the launcher so a stopped Docker Desktop can recover too.
function Update-DesktopShortcut([string]$url) {
    try {
        if (Test-AuthorMode) { return }
        $desk = [Environment]::GetFolderPath('Desktop')
        if (-not $desk) { return }
        $lnk = Join-Path $desk 'GoldCage 金丝笼.lnk'
        $entry = Join-Path $PSScriptRoot 'start.bat'
        $ws = New-Object -ComObject WScript.Shell
        $isNew = -not (Test-Path -LiteralPath $lnk)
        if ($isNew -and (Get-EnvValue 'DESKTOP_SHORTCUT')) { return }
        $s = $ws.CreateShortcut($lnk)
        if (-not $isNew) {
            if ($s.TargetPath -eq $entry -and -not $s.Arguments) { return }
            if ($s.Description -ne '打开 GoldCage 隔离桌面') { return }
        }
        $s.TargetPath = $entry
        $s.Arguments = ''
        $s.WorkingDirectory = $Root
        $icon = Join-Path $Root 'docs\assets\favicon.ico'
        if (Test-Path -LiteralPath $icon) { $s.IconLocation = "$icon,0" }
        $s.Description = '打开 GoldCage 隔离桌面'
        $s.Save()
        if (-not (Get-EnvValue 'DESKTOP_SHORTCUT')) { Set-EnvValue 'DESKTOP_SHORTCUT' '1' }
        if ($isNew) { Write-Host '以后可从 Windows 桌面的 GoldCage 图标启动。' }
    } catch { Write-Warning '未能创建快捷方式。仍可双击项目中的启动文件。' }
}

function Get-GcEngine {
    $kind = & docker info --format '{{.OSType}}' 2>$null
    if ($LASTEXITCODE -eq 0) { return [string]$kind }
    return ''
}

function Ensure-Docker {
    Write-Host '[1/5] 检查 Docker Desktop 和 Compose…' -ForegroundColor Cyan
    $base = Join-Path $env:ProgramFiles 'Docker\Docker'
    if (-not (Test-Path -LiteralPath (Join-Path $base 'Docker Desktop.exe')) -and $env:LOCALAPPDATA) {
        $perUser = Join-Path $env:LOCALAPPDATA 'Programs\DockerDesktop'
        if (Test-Path -LiteralPath (Join-Path $perUser 'Docker Desktop.exe')) { $base = $perUser }
    }
    $bin = Join-Path $base 'resources\bin'
    if (-not (Get-Command docker -ErrorAction SilentlyContinue) -and (Test-Path -LiteralPath "$bin\docker.exe")) {
        $env:Path = "$bin;$env:Path"
    }
    if (-not (Get-Command docker -ErrorAction SilentlyContinue)) {
        Write-Host '需要 Docker Desktop 和 WSL 2。安装完成后请启动 Docker Desktop，完成首次设置，再双击启动。'
        if (Get-Command winget.exe -ErrorAction SilentlyContinue) {
            $install = Read-Host '使用 Windows 包管理器安装 Docker Desktop？可能需要管理员权限和重启 [y/N]'
            if ($install -match '^(y|yes)$') {
                & winget.exe install --exact --id Docker.DockerDesktop --source winget
                if ($LASTEXITCODE -eq 0) {
                    Read-Host '请完成 Docker Desktop 首次设置，再次双击启动。按回车关闭' | Out-Null
                    exit 0
                }
            }
        }
        Fail '未检测到 Docker。请安装 https://docs.docker.com/desktop/setup/install/windows-install/'
    }
    if ($env:DOCKER_HOST -and -not $env:DOCKER_CONTEXT) { $endpoint = $env:DOCKER_HOST }
    else { $endpoint = & docker context inspect --format '{{.Endpoints.docker.Host}}' 2>$null }
    if (-not $endpoint -or $endpoint -notmatch '^(npipe|unix)://') { Fail '请先切换至本机 Docker Desktop 的 Linux 容器环境。' }
    $engine = Get-GcEngine
    if (-not $engine) {
        Write-Host '正在启动 Docker Desktop，首次运行请在 Docker 窗口完成设置…'
        $exe = Join-Path $base 'Docker Desktop.exe'
        if (Test-Path -LiteralPath $exe -PathType Leaf) { Start-Process -FilePath $exe -ErrorAction Stop }
        for ($i=1; $i -le 60; $i++) {
            Start-Sleep -Seconds 3
            $engine = Get-GcEngine
            if ($engine) { break }
            if ($i % 5 -eq 0) { Write-Host "等待 Docker 引擎就绪，已检查 $i 次。" }
        }
        if (-not $engine) { Fail 'Docker Desktop 未就绪。请确认 WSL 2、硬件虚拟化和 Docker 引擎状态，修复后双击重试。' }
    }
    if ($engine -ne 'linux') { Fail '请在 Docker Desktop 菜单中切换到 Linux containers 后再启动。' }
    $version = & docker compose version --short 2>$null
    if ($LASTEXITCODE -ne 0 -or $version -notmatch '^v?([0-9]+)\.' -or [int]$Matches[1] -lt 2) {
        Fail '需要 Docker Compose v2 或更高版本，请更新 Docker Desktop。'
    }
}

function ConvertTo-GcProjectPath([string]$Value) {
    $value = $Value.Trim().Replace('\','/').TrimEnd('/')
    # Docker Desktop and WSL may report the same Windows drive under a Linux prefix.
    return ($value -replace '^/(?:run/desktop/mnt/host|host_mnt|mnt)/([A-Za-z])/', '$1:/')
}

function Get-GcProject {
    # One snapshot includes stopped services. A short-lived helper cannot disappear
    # between listing the containers and reading each of its labels.
    $format = @(
        '{{.ID}}', '{{.Names}}', '{{.Label `com.docker.compose.service`}}',
        '{{.Label `com.docker.compose.oneoff`}}', '{{.Label `com.docker.compose.config-hash`}}',
        '{{.Label `com.docker.compose.container-number`}}', '{{.Label `com.docker.compose.project.working_dir`}}',
        '{{.Label `com.docker.compose.project.config_files`}}'
    ) -join '|'
    $rows = @(& docker ps -a --no-trunc --filter 'label=com.docker.compose.project=goldcage' --format $format 2>$null)
    if ($LASTEXITCODE -ne 0) { Fail '无法列出本机容器。请检查 Docker Desktop 后重试。' }

    $found = @{}
    $current = ConvertTo-GcProjectPath $Root
    foreach ($row in $rows) {
        $fields = $row -split '\|'
        if ($fields.Count -ne 8 -or $fields[0] -notmatch '^[0-9a-f]{64}$') {
            Fail '无法读取 Docker 项目标记。未启动或替换任何容器。'
        }
        $id,$name,$service,$oneoff,$hash,$number,$workingDir,$files = $fields
        if ($oneoff -eq 'True') { continue }
        $standard = $name -match '^/?goldcage[-_](desktop|net)[-_]\d+$'
        if ($standard -and $service -ne $Matches[1]) { Fail "容器 $name 的服务标记异常。未替换现有容器。" }
        if ($service -notin 'desktop','net') { continue }
        # Plain docker run inherits project/service labels from a Compose-built
        # image, but it has none of the service creation labels.
        if (-not ($standard -or $workingDir -or $files -or $oneoff -or $hash -or $number)) { continue }

        $project = ConvertTo-GcProjectPath $workingDir
        $config = ConvertTo-GcProjectPath (($files -split ',',2)[0])
        if ($config -match '^((?:[A-Za-z]:/|/).+)/compose\.yaml$') {
            $configDir = $Matches[1]
            if (-not $project) { $project = $configDir }
            elseif ($project -ne $configDir) { Fail "容器 $name 的工作目录与 compose.yaml 所在目录不一致，未替换原桌面。" }
        }
        if (-not $project) { Fail "无法确认容器 $name 的项目目录。Docker 缺少工作目录和有效的 compose.yaml 路径，未替换原桌面。" }
        if ($project -ne $current) {
            Fail "当前启动目录为 $Root，容器 $name 属于 $project。请从原目录运行 Start-GoldCage.cmd。"
        }
        if ($found.ContainsKey($service)) { Fail "检测到多个 $service 容器，请检查现有实例。" }
        $found[$service] = $id
    }
    return $found
}

function Test-GcRunning([string]$Id) {
    if (-not $Id) { return $false }
    $state = & docker inspect -f '{{.State.Status}}' $Id 2>$null
    return ($LASTEXITCODE -eq 0 -and $state -eq 'running')
}

function Get-GcPublishedPort([string]$Id) {
    $bound = & docker port $Id '3000/tcp' 2>$null
    if ($LASTEXITCODE -ne 0 -or @($bound).Count -ne 1 -or $bound -notmatch '^127\.0\.0\.1:(\d{1,5})$') { return 0 }
    return [int]$Matches[1]
}

function Get-GcDesktopPort {
    $value = Get-EnvValue 'DESKTOP_PORT'
    if (-not $value) { $value = '3000' }
    if ($value -notmatch '^[0-9]{1,5}$' -or [int]$value -lt 1 -or [int]$value -gt 65535) { Fail '.env 中 DESKTOP_PORT 必须是有效端口号。' }
    return [int]$value
}

# 每台安装独立的主机名和数据卷名：缺失或还是旧版本固定默认值时生成，之后保持不变
function Ensure-Identity {
    $h = Get-EnvValue 'BOX_HOSTNAME'
    if (-not $h -or $h -eq 'debian-desktop') {
        $names = 'alex amy andrew anna ben beth brian carlos chris claire daniel david diana emily emma eric ethan grace hannah henry isaac jack james jason jenny jessica john jordan josh julia kate kevin kyle laura leo linda lucas luke maria mark matt maya megan michael mike nate nick nina noah olivia omar paul peter rachel ryan sam sara sean sophia steve tom tony tyler victor will zoe' -split ' '
        $suf = 'desktop desktop desktop pc pc workstation linux debian dev home office tower' -split ' '
        $h = (Get-Random -InputObject $names) + '-' + (Get-Random -InputObject $suf)
        Set-EnvValue 'BOX_HOSTNAME' $h
        Write-Host "已生成主机名：$h"
    }
    $vol = Get-EnvValue 'DATA_VOLUME'
    if (-not $vol) {
        docker volume inspect claudebox-home *> $null
        if ($LASTEXITCODE -eq 0) { $vol = 'claudebox-home' } else { $vol = 'desktop_config' }
        Set-EnvValue 'DATA_VOLUME' $vol
    }
    if ($vol -notmatch '^[A-Za-z0-9][A-Za-z0-9_.-]*$') { Fail 'DATA_VOLUME 名称不合法。' }
    & docker volume inspect $vol *> $null
    if ($LASTEXITCODE -ne 0) {
        if ($existing.desktop -and -not (Get-EnvValue 'DATA_DIR')) { Fail '原有用户数据卷不可用，为避免创建空桌面已停止。' }
        & docker volume create $vol *> $null
        if ($LASTEXITCODE -ne 0) { Fail '无法创建 Docker 数据卷。' }
    }
}

function Normalize-GcDns([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "缺少 proxy/resolv.conf，请完整解压项目。" }
    $stock = "nameserver 1.1.1.1`nnameserver 8.8.8.8`n"
    $bytes = [IO.File]::ReadAllBytes($Path)
    $text = [Text.Encoding]::UTF8.GetString($bytes)
    if ($text.Equals($stock)) { return }
    $normalized = $text.TrimStart([char]0xfeff).Replace("`r`n","`n").TrimEnd([char]10)
    if (-not $normalized.Equals($stock.TrimEnd([char]10))) { return }
    if ((Get-Item -LiteralPath $Path -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "DNS 文件是链接，请先确认其目标。" }
    [IO.File]::WriteAllText($Path,$stock,[Text.UTF8Encoding]::new($false))
    Write-Host '已将模板 DNS 文件恢复为 Linux 换行。'
}

function New-GcProxyConfig([string]$Path, [string]$Server, [int]$Port) {
    if ($Port -lt 1 -or $Port -gt 65535 -or $Server -notmatch '^[A-Za-z0-9.-]+$') { throw '代理地址或端口格式无效。' }
    if (Test-Path -LiteralPath $Path) { throw '已有代理文件，未覆盖。' }
    $config = [IO.File]::ReadAllText($SingBoxExample) | ConvertFrom-Json -ErrorAction Stop
    $upstream = @($config.outbounds | Where-Object { $_.tag -eq 'upstream-proxy' })
    if ($upstream.Count -ne 1 -or $upstream[0].type -ne 'socks') { throw '代理模板缺少唯一的 SOCKS 上游。' }
    $upstream[0].server = $Server
    $upstream[0].server_port = $Port
    if ($Server -ne 'host.docker.internal' -and $upstream[0].PSObject.Properties['domain_resolver']) {
        $upstream[0].domain_resolver = 'bootstrap'
    }
    $json = ($config | ConvertTo-Json -Depth 32).Replace("`r`n","`n")
    $tmp = "$Path.$([guid]::NewGuid().ToString('N')).tmp"
    try {
        [IO.File]::WriteAllText($tmp, ($json + "`n"), [Text.UTF8Encoding]::new($false))
        [IO.File]::Move($tmp,$Path)
    } finally {
        if (Test-Path -LiteralPath $tmp -PathType Leaf) { [IO.File]::Delete($tmp) }
    }
}

function Test-GcHttp([string]$Url) {
    $response = $null
    try {
        $request = [Net.HttpWebRequest]::Create($Url)
        $request.Proxy = $null
        $request.AllowAutoRedirect = $false
        $request.KeepAlive = $false
        $request.Timeout = 2200
        $response = $request.GetResponse()
        return ([int]$response.StatusCode -eq 200)
    } catch { return $false }
    finally { if ($response) { $response.Close() } }
}

# The default proxy is only chosen for a new deployment. Existing proxy files
# and build arguments may deliberately use different routes.
function Test-GcProxy([string]$Server,[int]$Port) {
    $address = $Server
    if ($address -eq 'host.docker.internal') { $address = '127.0.0.1' }
    if ($address -eq '127.0.0.1' -and -not (Test-PortLocal $Port)) { return $false }
    $curl = Join-Path $env:SystemRoot 'System32\curl.exe'
    if (-not (Test-Path -LiteralPath $curl -PathType Leaf)) { Fail '找不到系统 curl.exe，请在 Windows 中安装或恢复 curl 后重试。' }
    foreach ($scheme in 'socks5h','http') {
        $code = & $curl -q -4 -s -o NUL --noproxy localhost --connect-timeout 5 -m 12 -w '%{http_code}' --proxy "${scheme}://${address}:$Port" 'https://github.com/' 2>$null
        if ($LASTEXITCODE -ne 0 -or $code -notmatch '^[23][0-9][0-9]$') {
            Write-Host "端口 $Port 的 $scheme 测试未通过，请检查混合端口及 GitHub 连接。" -ForegroundColor Yellow
            return $false
        }
    }
    return $true
}

function Select-GcProxy {
    $raw = '7890'
    while ($true) {
        $answer = $raw.Trim() -replace '^(http|socks5h?)://','' -replace '/+$',''
        if (-not $answer) { $answer = '7890' }
        if ($answer -match '^(?:([A-Za-z0-9.-]+):)?([0-9]{1,5})$') {
            $server = $Matches[1]
            $port = [int]$Matches[2]
            if (-not $server -or $server -in 'localhost','127.0.0.1') { $server = 'host.docker.internal' }
            if ($port -ge 1 -and $port -le 65535) {
                Write-Host "检测混合代理端口 $port 的 HTTP 和 SOCKS5 连接…"
                if (Test-GcProxy $server $port) { return @{ Server=$server; Port=$port } }
            }
        }
        Write-Host '请启动本机 Clash Verge，确认 HTTP 和 SOCKS5 共用一个端口。无需粘贴订阅或密码。'
        $raw = Read-Host '回车重试 7890，或输入其他混合端口、局域网 IP:端口，Q 退出'
        if ($null -eq $raw -or $raw.Trim() -eq 'q') { Fail '未选择可用代理，未启动新容器。' }
    }
}

function Initialize-GcConfig {
    Write-Host '[2/5] 检查项目、数据目录和网络配置…' -ForegroundColor Cyan
    foreach ($required in 'compose.yaml','desktop/Dockerfile','desktop/root/usr/local/bin/box-install-t3-code','proxy/resolv.conf') {
        if (-not (Test-Path -LiteralPath (Join-Path $Root $required) -PathType Leaf)) { Fail "缺少 $required。请将压缩包完整解压后启动。" }
    }
    $fresh = -not (Test-Path -LiteralPath $EnvFile -PathType Leaf)
    if ($fresh -and $existing.Count) { Fail '检测到原有容器但 .env 缺失。请先恢复原配置，未创建新项目。' }
    if ($fresh -and -not (Test-Path -LiteralPath $Example -PathType Leaf)) { Fail '缺少 .env.example，请完整解压项目。' }
    $selected = $null
    $custom = $null
    if (-not $fresh) { $custom = Get-EnvValue 'SINGBOX_CONFIG' }
    if ($custom) {
        if (-not (Test-Path -LiteralPath $custom -PathType Leaf)) { Fail 'SINGBOX_CONFIG 指定的网关文件找不到，已保留原设置。' }
    } elseif (-not (Test-Path -LiteralPath $SingBox -PathType Leaf)) {
        if ($existing.Count) { Fail '原有代理文件缺失，请恢复该文件后重试。不会重置代理。' }
        if (-not (Test-Path -LiteralPath $SingBoxExample -PathType Leaf)) { Fail '代理模板不完整。' }
        $selected = Select-GcProxy
    }
    if ($fresh) {
        & docker volume inspect desktop_config *> $null
        if ($LASTEXITCODE -eq 0) {
            $reuse = Read-Host '检测到已有 desktop_config 数据卷，可能包含登录信息。确认是你要沿用的数据卷？[y/N]'
            if ($reuse -notmatch '^(y|yes)$') { Fail '未使用现有卷。请确认原项目位置和数据卷名称。' }
        }
        $port = 3000
        while ((Test-PortLocal $port) -and $port -lt 3010) { $port++ }
        if (Test-PortLocal $port) { Fail '3000 至 3010 端口均已占用，请先释放一个端口。' }
        if ($port -ne 3000) { Write-Host "3000 已占用，本机新桌面将使用 $port。" }
        $dpi = (Get-ItemProperty 'HKCU:\Control Panel\Desktop\WindowMetrics' -Name AppliedDPI -ErrorAction SilentlyContinue).AppliedDPI
        $scale = if ($dpi -ge 115) { '2' } else { '1' }
        $text = [IO.File]::ReadAllText($Example).Replace("`r`n","`n")
        $text = $text.Replace('BOX_SCALE=2',"BOX_SCALE=$scale").Replace('DESKTOP_PORT=3000',"DESKTOP_PORT=$port")
        $text = $text.Replace('#DATA_DIR=', 'DATA_DIR=')
        if ($selected) {
            $address = if ($selected.Server -eq 'host.docker.internal') { [string]$selected.Port } else { "$($selected.Server):$($selected.Port)" }
            $text = $text.Replace('PROXY_PORT=7890',"PROXY_PORT=$address")
            $text = $text.Replace('PROXY_URL=http://host.docker.internal:7890',"PROXY_URL=http://$($selected.Server):$($selected.Port)")
        }
        [IO.File]::WriteAllText($EnvFile,$text,[Text.UTF8Encoding]::new($false))
    }
    if ($selected) {
        New-GcProxyConfig $SingBox $selected.Server $selected.Port
        Write-Host "已配置新项目代理端口 $($selected.Port)。"
    }
    Normalize-GcDns (Join-Path $Root 'proxy/resolv.conf')
    $data = Get-EnvValue 'DATA_DIR'
    if ($data -and $Action -ne 'config' -and -not (Test-Path -LiteralPath $data -PathType Container)) {
        Fail '原有 DATA_DIR 目录不可用。请先连接原磁盘，避免切换到空白桌面。'
    }
}

function Invoke-GcConfirmedUpgrade($Offer) {
    $updater = Join-Path $PSScriptRoot 'Upgrade-GoldCage.ps1'
    if (-not (Test-Path -LiteralPath $updater -PathType Leaf)) { Write-Warning '升级组件缺失，继续使用当前桌面。'; return }
    # The child takes the same mutex, then rechecks directory, revision and image.
    $script:lock.ReleaseMutex()
    $script:locked = $false
    $result = 1
    try {
        & $Offer.Program -NoLogo -NoProfile -ExecutionPolicy Bypass -File $updater -ProjectDir $Root -ExpectedRevision $Offer.Revision -ExpectedImage $Offer.Image
        $result = $LASTEXITCODE
    } catch { Write-Warning '无法启动升级程序。' }
    finally {
        try { $script:locked = $script:lock.WaitOne(0) } catch [Threading.AbandonedMutexException] { $script:locked = $true }
        if (-not $script:locked) { Fail '其他操作正在运行，稍后再启动。' }
    }
    if ($result -ne 0) {
        $now = Get-GcProject
        if (-not $now.desktop -or -not $now.net) { Fail '未找到原桌面或网关，请查看上方恢复提示。' }
        $current = & docker inspect -f '{{.Image}}' $now.desktop 2>$null
        if ($current -cne $Offer.Image -or -not (Test-GcRunning $now.desktop) -or -not (Test-GcRunning $now.net)) {
            Fail '无法确认原桌面已恢复，请按上方提示核对原项目目录和数据卷。'
        }
        Write-Warning '升级未完成，保留原版本。'
        Read-Host '按回车打开原桌面' | Out-Null
    }
}

function Wait-GcDesktop([int]$Port,[bool]$OpenBrowser,[bool]$AfterUpdate = $false) {
    $url = "http://127.0.0.1:$Port/"
    Write-Host "[5/5] 等待桌面就绪  $url" -ForegroundColor Cyan
    $live = Get-GcProject
    if (-not $live.net -or -not $live.desktop) { Fail '未找到当前项目的桌面和网关。请检查 Docker Desktop。' }
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $next = 15
    $ready = $false
    while ($clock.Elapsed.TotalSeconds -lt 300) {
        $actual = Get-GcPublishedPort $live.net
        if ($actual -and $actual -ne $Port) { Fail "运行中网关的端口与 .env 不符。请先核对 DESKTOP_PORT，当前端口为 $actual。" }
        if ($actual -eq $Port -and (Test-GcRunning $live.net) -and (Test-GcRunning $live.desktop) -and (Test-GcHttp $url)) {
            $ready = $true
            break
        }
        if ($clock.Elapsed.TotalSeconds -ge $next) {
            Write-Host "已等待 $next 秒，首次启动会初始化桌面，请保持窗口打开。"
            $next += 15
            foreach ($svc in 'net','desktop') {
                $status = & docker inspect -f '{{.State.Status}}' $live[$svc] 2>$null
                if ($status -in 'exited','dead','restarting') { Fail "$svc 容器状态异常（$status），请检查 Docker Desktop 的容器状态。" }
            }
        }
        Start-Sleep -Seconds 2
    }
    if (-not $ready) { Fail '桌面在 5 分钟内没有响应。请检查 Docker 和网关日志，稍后可再次双击启动。' }
    if (-not $AfterUpdate -and ($Action -eq 'start' -or $script:BuiltFrom)) {
        $offer = $null
        try {
            $currentImage = & docker inspect -f '{{.Image}}' $live.desktop 2>$null
            if ($LASTEXITCODE -ne 0 -or $currentImage -cnotmatch '^sha256:[a-f0-9]{64}$') { throw '无法读取桌面镜像。' }
            if ($Action -eq 'start') { $offer = Get-GcUpgradeOffer $currentImage $script:BuiltFrom $script:BuiltNow }
            elseif ($script:BuiltFrom) { Save-GcVersion $Root $currentImage $script:BuiltFrom }
        } catch { Write-Warning '本次未能核实仓库版本，继续启动原桌面。下次启动会重试。' }
        if ($offer) {
            Invoke-GcConfirmedUpgrade $offer
            # A cutover replaces the desktop ID. Revalidate it before opening a window.
            Wait-GcDesktop $Port $OpenBrowser $true
            return
        }
    }
    if ($OpenBrowser) {
        Write-Host "桌面已就绪  $url" -ForegroundColor Green
        Update-DesktopShortcut $url
        try { Open-Desktop $url } catch { Write-Warning "自动打开失败，请在浏览器访问 $url" }
    }
    if (-not $script:WasRunning) {
        & docker exec $live.desktop curl -q -4 -sS --noproxy '*' --max-time 10 -o /dev/null https://github.com/ *> $null
        if ($LASTEXITCODE -ne 0) {
            Write-Warning '本地桌面已就绪，但容器访问 GitHub 未通过。请检查本机代理端口和容器 DNS。'
            $script:NetworkWarning = $true
        }
    }
    if ($Action -ne 'hostrun' -and (Get-EnvValue 'HOSTRUN_ENABLED') -eq '1' -and
        ((Get-EnvValue 'SKILLS_DIR') -or (Get-EnvValue 'CODE_DIR'))) {
        Ensure-Hostrun $false
    }
}

function Get-GcComposeFiles {
    if (Test-Path -LiteralPath (Join-Path $Root 'compose.custom.yaml') -PathType Leaf) {
        '-f'; 'compose.yaml'
        foreach ($file in 'compose.override.yaml','compose.override.yml') {
            if (Test-Path -LiteralPath (Join-Path $Root $file) -PathType Leaf) { '-f'; $file; break }
        }
        '-f'; 'compose.custom.yaml'
    }
}

function Start-Box([bool]$OpenBrowser = $true) {
    $port = Get-GcDesktopPort
    $script:WasRunning = (Test-GcRunning $existing.net) -and (Test-GcRunning $existing.desktop)
    if ($Action -eq 'start' -and $existing.net -and $existing.desktop) {
        Write-Host '[3/5] 复用原有桌面和配置，跳过构建。'
        Write-Host '[4/5] 检查原有容器…'
        foreach ($svc in 'net','desktop') {
            if (-not (Test-GcRunning $existing[$svc])) {
                & docker start $existing[$svc] *> $null
                if ($LASTEXITCODE -ne 0) { Fail "无法启动 $svc 容器，请检查端口占用和 Docker Desktop。未重建容器。" }
            }
        }
        Wait-GcDesktop $port $OpenBrowser
        return
    }

    if (-not (Test-GcRunning $existing.net) -and (Test-PortLocal $port)) {
        Fail "本机端口 $port 已被占用，未改动现有端口设置。请先释放该端口。"
    }
    if ($Action -notin 'config','hostrun') { Setup-Dirs $false }
    Ensure-Identity
    $files = @(Get-GcComposeFiles)
    & docker compose @files config --quiet
    if ($LASTEXITCODE -ne 0) { Fail 'Compose 配置校验失败，请核对 .env、数据目录和自定义配置。' }
    $img = Get-EnvValue 'DESKTOP_IMAGE'
    if (-not $img) { $img = 'goldcage-desktop:latest' }
    & docker image inspect $img *> $null
    $missing = $LASTEXITCODE -ne 0
    if ($missing -or $Action -eq 'rebuild' -or (-not $existing.desktop -and -not (Get-EnvValue 'DESKTOP_IMAGE'))) {
        Write-Host '[3/5] 构建桌面，自动安装 Claude、Chrome 和 T3 Code 稳定版。首次会下载数 GB，请勿关闭窗口。' -ForegroundColor Cyan
        try {
            if ($Action -eq 'rebuild') {
                # Files may have been edited or replaced since the previous build.
                $latestSource = Get-GcMainRevision
                if (Test-GcCurrentFiles $Root $latestSource) { $script:BuiltFrom = $latestSource }
                elseif ($existing.desktop) {
                    $priorImage = & docker inspect -f '{{.Image}}' $existing.desktop 2>$null
                    $prior = Get-GcImageRevision $priorImage
                    if ($prior -and (Test-GcCurrentFiles $Root $prior)) { $script:BuiltFrom = $prior }
                }
            } elseif (-not $existing.desktop -and -not (Test-Path -LiteralPath (Join-Path $Root '.goldcage-version.json'))) {
                $script:BuiltFrom = Get-GcSourceRevision $Root
            }
        } catch { Write-Warning '无法确认本地源码版本，构建后将按文件核对。' }
        $buildArgs = @('compose','--progress','plain') + $files + @('build','--build-arg',"T3_CODE_REFRESH=$([guid]::NewGuid().ToString())")
        if ($Action -eq 'rebuild') {
            & docker compose @files pull --ignore-buildable
            if ($LASTEXITCODE -ne 0) { Fail '拉取网关镜像失败，原容器未切换。' }
            $buildArgs += '--pull'
        }
        & docker @buildArgs desktop
        if ($LASTEXITCODE -ne 0) { Fail '镜像构建失败。请检查上方报错和代理，修复后再次双击，Docker 可复用已完成的构建层。' }
        $script:BuiltNow = $true
    } else { Write-Host '[3/5] 已有本地桌面镜像，跳过构建。' }
    Write-Host '[4/5] 启动网关和桌面…' -ForegroundColor Cyan
    $override = Join-Path $Root 'compose.override.yaml'
    if (-not (Test-Path -LiteralPath $override) -and -not (Test-Path -LiteralPath (Join-Path $Root 'compose.override.yml'))) {
        & docker run --rm --pull never --network none --read-only --cap-drop=ALL --entrypoint /usr/bin/test $img -d /sys/devices/virtual/dmi/id *> $null
        if ($LASTEXITCODE -eq 0) { [IO.File]::Copy((Join-Path $Root 'compose.dmi.yaml'),$override,$false) }
    }
    $files = @(Get-GcComposeFiles)
    & docker compose @files up -d --no-build
    if ($LASTEXITCODE -ne 0) { Fail '启动失败。请检查 Docker 输出，保留当前目录和数据卷后重试。' }
    Wait-GcDesktop $port $OpenBrowser
}

function Select-GcDesktop {
    Write-Host '  1   个人桌面（默认，使用原来的账号和代理）'
    Write-Host '  2   访客桌面（独立数据卷，不共享 Windows 目录）'
    Write-Host '  3   同时启动个人和访客桌面'
    Write-Host '  4   只停止访客桌面，保留访客数据'
    Write-Host '  5   可视化多环境控制面板（个人实例）'
    Write-Host '  Q   退出'
    while ($true) {
        $choice = Read-Host '请选择 [1/2/3/4/5/Q]'
        if ($null -eq $choice) { return 'quit' }
        switch ($choice.Trim()) {
            ''  { return 'personal' }
            '1' { return 'personal' }
            '2' { return 'guest' }
            '3' { return 'both' }
            '4' { return 'stopGuest' }
            '5' { return 'panel' }
            'q' { return 'quit' }
            default { Write-Host '请输入 1、2、3、4、5 或 Q。' -ForegroundColor Yellow }
        }
    }
}

$Example = Join-Path $Root '.env.example'
$SingBox = Join-Path $Root 'proxy/sing-box.json'
$SingBoxExample = Join-Path $Root 'proxy/sing-box.json.example'
$lock = [Threading.Mutex]::new($false,'GoldCageUpgrade-default-local')
$locked = $false
try {
    try { $locked = $lock.WaitOne(0) } catch [Threading.AbandonedMutexException] { $locked = $true }
    if (-not $locked) { Fail '已有启动或升级任务运行，请先等它完成。' }
    Write-Host 'GoldCage  |  Windows' -ForegroundColor Cyan
    if ($Action -ne 'start') {
        if ($Desktop -notin 'menu','personal') { Fail '配置、重建和 hostrun 仅适用于个人桌面。' }
        $Desktop = 'personal'
    } elseif ($Desktop -eq 'menu') {
        $picked = Select-GcDesktop
        if ($picked -eq 'quit') { exit 0 }
        $Desktop = $picked
    }
    if ($Desktop -eq 'panel') {
        $panel = Join-Path $Root 'launcher/server.ps1'
        if (-not (Test-Path -LiteralPath $panel -PathType Leaf) -or
            -not (Test-Path -LiteralPath $renderer -PathType Leaf)) {
            Fail '缺少面板文件，请从最新 ZIP 运行 Upgrade-Existing.cmd 补齐。'
        }
        $lock.ReleaseMutex()
        $locked = $false
        & $panel
        exit 0
    }
    Ensure-Docker
    if (($env:COMPOSE_PROJECT_NAME -and $env:COMPOSE_PROJECT_NAME -ne 'goldcage') -or
        $env:COMPOSE_FILE -or $env:COMPOSE_ENV_FILES -or $env:COMPOSE_DISABLE_ENV_FILE -in '1','true') {
        Fail '检测到外部 Compose 项目或配置文件设置。请清除当前窗口的 COMPOSE_* 覆盖项后重试。'
    }
    $script:NetworkWarning = $false
    $script:BuiltFrom = ''
    $script:BuiltNow = $false
    $versionLib = Join-Path $PSScriptRoot 'GoldCage.Version.ps1'
    if (Test-Path -LiteralPath $versionLib -PathType Leaf) { . $versionLib }
    if ($Desktop -in 'guest','both','stopGuest') {
        $guestLib = Join-Path $PSScriptRoot 'GoldCage.Guest.ps1'
        if (-not (Test-Path -LiteralPath $guestLib -PathType Leaf)) { Fail '缺少访客启动组件，请从本仓库升级或完整解压 ZIP。' }
        . $guestLib
        if ($Desktop -ne 'both') {
            Invoke-GcGuest -Stop:($Desktop -eq 'stopGuest')
            exit 0
        }
    }
    $existing = Get-GcProject
    Initialize-GcConfig
    if ((Get-EnvValue 'DATA_VOLUME') -eq 'goldcage_guest_profile' -or (Get-EnvValue 'DESKTOP_PORT') -eq '13001') {
        Fail '个人桌面不可使用访客数据卷或访客专用端口。'
    }
    if ($Action -eq 'config') {
        Setup-Dirs $true
        Write-Host '更换用户数据目录不会搬迁旧数据，应用设置可能重建桌面。请先保存工作。'
        if ((Read-Host '应用设置并重启桌面？[Y/n]') -match '^[nN]') { exit 0 }
    }
    if ($Action -eq 'hostrun') {
        if ((Get-EnvValue 'HOSTRUN_ENABLED') -eq '0' -or -not ((Get-EnvValue 'SKILLS_DIR') -or (Get-EnvValue 'CODE_DIR'))) {
            Setup-HostrunDirs $true
        }
        if ((Get-EnvValue 'HOSTRUN_ENABLED') -eq '0') { Write-Host '未启用宿主机互通。'; exit 0 }
        Start-Box $false
        Ensure-Hostrun $true
        Read-Host '按回车关闭' | Out-Null
    } else {
        if ($Action -eq 'start' -and ((Get-EnvValue 'BOX_LOCKED_IP') -or (Get-EnvValue 'BOX_TZ'))) {
            & $manager -Action verify-outlet
            if ($LASTEXITCODE -ne 0) { Fail '出口核对未完成，未继续启动个人桌面。' }
        }
        Start-Box $true
        if ($Desktop -eq 'both') { Invoke-GcGuest -SkipUpdateCheck }
        if ($script:NetworkWarning) { Read-Host '请确认网络提示，按回车关闭此窗口' | Out-Null }
    }
} catch {
    Write-Host "启动未完成。$($_.Exception.Message)" -ForegroundColor Red
    exit 1
} finally {
    if ($locked) { $lock.ReleaseMutex() }
    $lock.Dispose()
}
exit 0
