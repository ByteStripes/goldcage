# GoldCage 启动器本地后台服务与原生窗口应用安装器（Windows 原生 PowerShell 5.1+，零外部依赖、免管理员权限）
# 用法：
#   powershell -NoProfile -ExecutionPolicy Bypass -File launcher\server.ps1              # 启动服务并打开独立 App 窗口 + 安装本机应用快捷方式
#   powershell -NoProfile -ExecutionPolicy Bypass -File launcher\server.ps1 -InstallOnly # 仅安装开始菜单与桌面 GoldCage 应用
#   powershell -NoProfile -ExecutionPolicy Bypass -File launcher\server.ps1 -Daemon      # 后台常驻监听模式
param(
    [switch]$Daemon,
    [switch]$InstallOnly,
    [switch]$NoBrowser,
    [int]$ListenPort = 3399
)

$ErrorActionPreference = 'Continue'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$Root = Split-Path -Parent $PSScriptRoot
Set-Location -LiteralPath $Root -ErrorAction Stop
$StateFile    = Join-Path $Root '.launcher-state'
$TaskDir      = Join-Path $Root '.launcher-tasks'
$RenderScript = Join-Path $Root 'proxy\render-singbox.ps1'
$GoldCagePs1  = Join-Path $Root 'windows\GoldCage.Instances.ps1'
$UiHtmlPath   = Join-Path $Root 'launcher\ui\index.html'

if (-not (Test-Path -LiteralPath $TaskDir)) {
    New-Item -ItemType Directory -Force -Path $TaskDir | Out-Null
}

function Test-LocalPort([int]$P) {
    $c = New-Object Net.Sockets.TcpClient
    try { return ($c.ConnectAsync('127.0.0.1', $P).Wait(350) -and $c.Connected) } catch { return $false } finally { $c.Close() }
}

function Open-AppWindow([string]$Url) {
    $pf86 = ${env:ProgramFiles(x86)}
    $candidates = @(
        "$env:ProgramFiles\Google\Chrome\Application\chrome.exe",
        "$pf86\Google\Chrome\Application\chrome.exe",
        "$env:LOCALAPPDATA\Google\Chrome\Application\chrome.exe",
        "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe",
        "$pf86\Microsoft\Edge\Application\msedge.exe"
    )
    foreach ($exe in $candidates) {
        if ($exe -and (Test-Path -LiteralPath $exe)) {
            Start-Process -FilePath $exe -ArgumentList @("--app=$Url", "--window-size=1160,800") | Out-Null
            return
        }
    }
    Start-Process $Url | Out-Null
}

function Ensure-GoldCageIcon {
    $icoPath = Join-Path $Root 'launcher\goldcage.ico'
    if (Test-Path -LiteralPath $icoPath) { return $icoPath }
    $pngPath = Join-Path $Root 'docs\assets\apple-touch-icon.png'
    if (-not (Test-Path -LiteralPath $pngPath)) { return '' }
    try {
        Add-Type -AssemblyName System.Drawing -ErrorAction Stop
        $pngBytes = [IO.File]::ReadAllBytes($pngPath)
        $bmp = [System.Drawing.Image]::FromFile($pngPath)
        $w = if ($bmp.Width -ge 256) { 0 } else { [byte]$bmp.Width }
        $h = if ($bmp.Height -ge 256) { 0 } else { [byte]$bmp.Height }
        $bmp.Dispose()
        $ms = New-Object IO.MemoryStream
        $bw = New-Object IO.BinaryWriter($ms)
        # ICONDIR (1 PNG-encoded Vista+ icon entry)
        $bw.Write([uint16]0); $bw.Write([uint16]1); $bw.Write([uint16]1)
        $bw.Write([byte]$w); $bw.Write([byte]$h); $bw.Write([byte]0); $bw.Write([byte]0)
        $bw.Write([uint16]1); $bw.Write([uint16]32)
        $bw.Write([uint32]$pngBytes.Length)
        $bw.Write([uint32]22)
        $bw.Write($pngBytes)
        $bw.Flush()
        [IO.File]::WriteAllBytes($icoPath, $ms.ToArray())
        $bw.Close(); $ms.Close()
        return $icoPath
    } catch { return '' }
}

function Install-WindowsGoldCageApp {
    $vbsPath = Join-Path $Root 'launcher\GoldCageApp.vbs'
    $psPath  = Join-Path $Root 'launcher\server.ps1'
    $vbs = @(
        'Set sh = CreateObject("WScript.Shell")',
        ('cmd = "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File ""' + $psPath + '"""'),
        'sh.Run cmd, 0, False'
    ) -join "`r`n"
    [IO.File]::WriteAllText($vbsPath, $vbs, [Text.Encoding]::Default)

    $ico = Ensure-GoldCageIcon
    $wsh = New-Object -ComObject WScript.Shell
    $targets = @()
    $desk = [Environment]::GetFolderPath('Desktop')
    $smenu = [Environment]::GetFolderPath('Programs')
    if ($desk)  { $targets += (Join-Path $desk  'GoldCage.lnk') }
    if ($smenu) { $targets += (Join-Path $smenu 'GoldCage.lnk') }

    foreach ($lnkPath in $targets) {
        try {
            $sc = $wsh.CreateShortcut($lnkPath)
            $sc.TargetPath = "$env:SystemRoot\System32\wscript.exe"
            $sc.Arguments  = ('"' + $vbsPath + '"')
            $sc.WorkingDirectory = $Root
            $sc.Description = 'GoldCage 多环境隔离启动器'
            if ($ico) { $sc.IconLocation = "$ico,0" }
            $sc.Save()
        } catch { }
    }
}

if ($InstallOnly) {
    Install-WindowsGoldCageApp
    exit 0
}

if (-not $Daemon) {
    Install-WindowsGoldCageApp
    if (Test-Path -LiteralPath $StateFile) {
        $st = (Get-Content -LiteralPath $StateFile -Raw -Encoding UTF8).Trim()
        if ($st -match '^(\d+):(\d+)$') {
            $oldPort = [int]$Matches[2]
            try {
                $ping = Invoke-RestMethod -UseBasicParsing -TimeoutSec 1 -Uri "http://127.0.0.1:$oldPort/api/ping"
                if ($ping.ok) {
                    if (-not $NoBrowser) { Open-AppWindow "http://127.0.0.1:$oldPort" }
                    Write-Host "✓ GoldCage 启动器已在运行：http://127.0.0.1:$oldPort" -ForegroundColor Green
                    exit 0
                }
            } catch { }
        }
        Remove-Item -LiteralPath $StateFile -Force -ErrorAction SilentlyContinue
    }

    Start-Process -FilePath 'powershell.exe' -WindowStyle Hidden -ArgumentList @(
        '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $PSCommandPath + '"'), '-Daemon', '-ListenPort', "$ListenPort"
    ) | Out-Null

    for ($i = 0; $i -lt 35; $i++) {
        if (Test-Path -LiteralPath $StateFile) {
            $st = (Get-Content -LiteralPath $StateFile -Raw -Encoding UTF8).Trim()
            if ($st -match '^(\d+):(\d+)$') {
                $prt = [int]$Matches[2]
                try {
                    $ping = Invoke-RestMethod -UseBasicParsing -TimeoutSec 1 -Uri "http://127.0.0.1:$prt/api/ping"
                    if ($ping.ok) {
                        if (-not $NoBrowser) { Open-AppWindow "http://127.0.0.1:$prt" }
                        Write-Host "✓ GoldCage 启动器已启动：http://127.0.0.1:$prt" -ForegroundColor Green
                        Write-Host "✓ 已在桌面与开始菜单安装「GoldCage」应用，点击即可独立窗口操作 Claude" -ForegroundColor Green
                        exit 0
                    }
                } catch { }
            }
        }
        Start-Sleep -Milliseconds 180
    }
    Write-Host "✗ 启动器本地服务未能就绪" -ForegroundColor Red
    exit 1
}

# ================= Daemon 模式：127.0.0.1 本地安全 HTTP/JSON 服务 =================
$TokenFile = Join-Path $Root '.launcher-token'
$BootToken = ''
if (Test-Path -LiteralPath $TokenFile) {
    $savedTok = (Get-Content -LiteralPath $TokenFile -Raw -Encoding UTF8).Trim()
    if ($savedTok -match '^[0-9a-f]{32}$') { $BootToken = $savedTok }
}
if (-not $BootToken) {
    $BootToken = ([guid]::NewGuid().ToString('N') + [guid]::NewGuid().ToString('N')).Substring(0, 32)
    [IO.File]::WriteAllText($TokenFile, "$BootToken`n", (New-Object Text.UTF8Encoding($false)))
}
$Listener = $null
$Port = $ListenPort
for ($try = 0; $try -lt 40; $try++) {
    try {
        $l = New-Object System.Net.Sockets.TcpListener([Net.IPAddress]::Loopback, $Port)
        $l.Start()
        $Listener = $l
        break
    } catch { $Port++ }
}
if (-not $Listener) { exit 1 }
[IO.File]::WriteAllText($StateFile, "${PID}:$Port`n", (New-Object Text.UTF8Encoding($false)))

function New-JsonArr([object[]]$Items) {
    $l = New-Object System.Collections.Generic.List[object]
    foreach ($it in $Items) { [void]$l.Add($it) }
    return ,$l
}

function Read-EnvMap([string]$Path) {
    $m = @{}
    if (-not (Test-Path -LiteralPath $Path)) { return $m }
    foreach ($ln in (Get-Content -LiteralPath $Path -Encoding UTF8)) {
        if ($ln -match '^\s*#' -or $ln -notmatch '^([A-Za-z0-9_]+)=(.*)$') { continue }
        $m[$Matches[1]] = $Matches[2]
    }
    return $m
}

function Write-EnvKey([string]$Path, [string]$Key, [string]$Val) {
    $Val = $Val -replace '[\r\n]+', ' '
    $lines = New-Object System.Collections.Generic.List[string]
    if (Test-Path -LiteralPath $Path) {
        foreach ($l in (Get-Content -LiteralPath $Path -Encoding UTF8)) { $lines.Add($l) }
    }
    $done = $false
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if (-not $done -and $lines[$i] -match "^#?$Key=") { $lines[$i] = "$Key=$Val"; $done = $true }
    }
    if (-not $done) { $lines.Add("$Key=$Val") }
    [IO.File]::WriteAllText($Path, (($lines -join "`n") + "`n"), (New-Object Text.UTF8Encoding($false)))
}

function Mask-NodeUrl([string]$u) {
    if (-not $u) { return '' }
    if ($u -match '^([A-Za-z0-9+.\-]+://)([^@#\?]+)@(.+)$') { return "$($Matches[1])***@$($Matches[3])" }
    if ($u -match '^(?i)(vmess://)(.{10}).+$') { return "$($Matches[1])$($Matches[2])..." }
    if ($u -match '^(?i)(https?://[^/\?]+)(/.*)$') { return "$($Matches[1])/***" }
    return $u
}

function Get-ProjectPrefix {
    $cy = Join-Path $Root 'compose.yaml'
    if (Test-Path -LiteralPath $cy) {
        $raw = Get-Content -LiteralPath $cy -Raw -Encoding UTF8
        if ($raw -match '(?m)^name:\s*([A-Za-z0-9_\-]+)') { return $Matches[1] }
    }
    return 'goldcage'
}

function Get-LauncherState {
    $prefix = Get-ProjectPrefix
    $defEnvPath = Join-Path $Root '.env'
    $exPath     = Join-Path $Root '.env.example'
    if (-not (Test-Path -LiteralPath $defEnvPath) -and (Test-Path -LiteralPath $exPath)) {
        Copy-Item -LiteralPath $exPath -Destination $defEnvPath
    }
    $defMap = Read-EnvMap $defEnvPath

    $author = $false
    if ($defMap['LICENSE_KEY']) {
        $sha = [Security.Cryptography.SHA256]::Create()
        $bytes = $sha.ComputeHash([Text.Encoding]::UTF8.GetBytes("goldcage:" + $defMap['LICENSE_KEY']))
        $hex = -join ($bytes | ForEach-Object { $_.ToString('x2') })
        if ($hex -eq '76e07f789a5074dc0fb094b45fc53f34887083f9656dc41f3f199ed703e89a4d') { $author = $true }
    }

    $dRun = $false; $ncpu = 0; $memGb = 0; $imgReady = $false
    if (Get-Command docker -ErrorAction SilentlyContinue) {
        try {
            $di = (docker info --format '{{.NCPU}}|{{.MemTotal}}' 2>$null)
            if ($LASTEXITCODE -eq 0 -and $di -match '^(\d+)\|(\d+)') {
                $dRun = $true
                $ncpu = [int]$Matches[1]
                $memGb = [int]([math]::Round(([double]$Matches[2]) / 1GB))
                $imgName = if ($defMap['DESKTOP_IMAGE']) { $defMap['DESKTOP_IMAGE'] } elseif ($prefix -eq 'goldcage-author') { 'goldcage-author-desktop:local' } else { 'goldcage-desktop:latest' }
                docker image inspect $imgName *> $null
                if ($LASTEXITCODE -eq 0) { $imgReady = $true }
            }
        } catch { }
    }

    $names = @('default')
    $instDir = Join-Path $Root 'instances'
    if (Test-Path -LiteralPath $instDir -PathType Container) {
        foreach ($d in (Get-ChildItem -LiteralPath $instDir -Directory | Sort-Object Name)) {
            if ($d.Name -eq 'guest' -or ($d.Attributes -band [IO.FileAttributes]::ReparsePoint)) { continue }
            if (Test-Path -LiteralPath (Join-Path $d.FullName '.env')) { $names += $d.Name }
        }
    }

    $instList = New-Object System.Collections.Generic.List[object]
    $usedVols = @{}
    $seenProjs = @{}
    $discProjs = @{}

    if ($dRun) {
        try {
            $psLines = @(docker ps -a --filter 'label=com.docker.compose.config-hash' --format '{{.ID}}|{{.State}}|{{.Label `com.docker.compose.oneoff`}}|{{.Label `com.docker.compose.project`}}|{{.Label `com.docker.compose.service`}}|{{.Label `com.docker.compose.project.working_dir`}}' 2>$null)
            foreach ($ln in $psLines) {
                $sp = $ln -split '\|', 6
                if ($sp.Count -lt 6 -or $sp[2] -eq 'True') { continue }
                $cid = $sp[0]; $cst = $sp[1]; $pj = $sp[3]; $svc = $sp[4]; $wd = $sp[5]
                if ($pj -eq 'goldcage-guest') { continue }
                if ($pj -notmatch '^(goldcage|claudebox)(-[A-Za-z0-9_\-]+)?$') { continue }
                if ($svc -notin @('desktop', 'net')) { continue }
                if (-not $discProjs.ContainsKey($pj)) { $discProjs[$pj] = @{ project = $pj; workdir = $wd; running = $false } }
                if ($wd -and -not $discProjs[$pj].workdir) { $discProjs[$pj].workdir = $wd }
                if ($svc -eq 'desktop') {
                    $discProjs[$pj].desktop_cid = $cid
                    if ($cst -eq 'running') { $discProjs[$pj].running = $true }
                    try {
                        $mounts = ConvertFrom-Json -InputObject (docker inspect --format '{{json .Mounts}}' $cid 2>$null)
                        foreach ($m in $mounts) { if ($m.Destination -eq '/config') { $discProjs[$pj].data_volume = $(if ($m.Name) { [string]$m.Name } else { [string]$m.Source }) } }
                        if ($cst -eq 'running') {
                            $meta = (docker exec $cid sh -c 'v=""; p=""; [ -r /config/.identity ] && { v=$(grep -E "^VENDOR=" /config/.identity | head -n1 | cut -d= -f2- | sed "s/\\\\ / /g"); p=$(grep -E "^PRODUCT=" /config/.identity | head -n1 | cut -d= -f2- | sed "s/\\\\ / /g"); }; if [ -f /config/.region ] && [ ! -L /config/.region ]; then while IFS== read -r k v0; do v0=$(printf "%s" "$v0" | tr -d "\042\r|"); case "$k" in SAVED_COUNTRY) SAVED_COUNTRY="$v0";; SAVED_IP) SAVED_IP="$v0";; SAVED_CITY) SAVED_CITY="$v0";; SAVED_TZ) SAVED_TZ="$v0";; SAVED_LANG) SAVED_LANG="$v0";; esac; done < /config/.region; fi; [ -z "$SAVED_TZ" ] && [ -r /etc/timezone ] && SAVED_TZ=$(cat /etc/timezone); printf "%s|%s|%s|%s|%s|%s\n" "${v}${p:+ $p}" "$SAVED_IP" "$SAVED_COUNTRY" "$SAVED_CITY" "$SAVED_TZ" "$SAVED_LANG"' 2>$null) -join ''
                            $mp = $meta -split '\|', 6
                            if ($mp.Count -ge 6) {
                                $discProjs[$pj].hw = ($mp[0] -replace '\\ ', ' '); $discProjs[$pj].ip = $mp[1]; $discProjs[$pj].cc = $mp[2]
                                $discProjs[$pj].city = $mp[3]; $discProjs[$pj].tz = $mp[4]; $discProjs[$pj].lang = $mp[5]
                            }
                        }
                    } catch { }
                } elseif ($svc -eq 'net') {
                    try {
                        $fields = (docker inspect --format '{{.Config.Hostname}}|{{json .NetworkSettings.Ports}}|{{json .Mounts}}' $cid 2>$null) -split '\|',3
                        $discProjs[$pj].hostname = [string]$fields[0]
                        $p3000 = (ConvertFrom-Json -InputObject $fields[1]).'3000/tcp'
                        $mounts = ConvertFrom-Json -InputObject $fields[2]
                        if ($p3000 -and $p3000[0].HostPort) { $discProjs[$pj].host_port = [int]$p3000[0].HostPort }
                        foreach ($m in $mounts) { if ($m.Destination -eq '/etc/sing-box/config.json' -and $m.Source) { $discProjs[$pj].sb_path = [string]$m.Source } }
                    } catch { }
                }
            }
        } catch { }
    }

    $runCnt = 0; $stopCnt = 0
    $defPort = if ($prefix -eq 'goldcage-author') { 3317 } else { 3000 }

    foreach ($nm in $names) {
        $proj = if ($nm -eq 'default') { $prefix } else { "$prefix-$nm" }
        $dinfo = if ($discProjs.ContainsKey($proj)) { $discProjs[$proj] } elseif ($nm -eq 'default' -and $discProjs.ContainsKey('claudebox')) { $discProjs['claudebox'] } else { $null }
        $seenProjs[$proj] = $true
        if ($nm -eq 'default' -and $discProjs.ContainsKey('claudebox')) { $seenProjs['claudebox'] = $true }

        $ef = if ($nm -eq 'default') { $defEnvPath } else { Join-Path $instDir "$nm\.env" }
        $em = Read-EnvMap $ef
        if ($em['DATA_VOLUME'] -eq 'goldcage_guest_profile' -or $em['DESKTOP_PORT'] -eq '13001' -or
            ($dinfo -and $dinfo.data_volume -eq 'goldcage_guest_profile')) { continue }
        $prt = if ($em['DESKTOP_PORT']) { [int]$em['DESKTOP_PORT'] } elseif ($dinfo -and $dinfo.host_port) { [int]$dinfo.host_port } else { $defPort }
        $isUp = if ($dinfo -and $dinfo.running) { $true } else { ($dRun -and (Test-LocalPort $prt)) }
        if ($isUp) { $runCnt++ } else { $stopCnt++ }

        $sbRel = if ($em['SINGBOX_CONFIG']) { $em['SINGBOX_CONFIG'] } elseif ($nm -eq 'default') { './proxy/sing-box.json' } else { "./instances/$nm/sing-box.json" }
        $sbAbs = if ($dinfo -and $dinfo.sb_path -and (Test-Path -LiteralPath $dinfo.sb_path)) { $dinfo.sb_path } else { Join-Path $Root (($sbRel -replace '^\./', '') -replace '/', '\') }
        $obProto = ''; $obEp = ''
        if (Test-Path -LiteralPath $sbAbs) {
            try {
                $j = Get-Content -LiteralPath $sbAbs -Raw -Encoding UTF8 | ConvertFrom-Json
                $ob = $j.outbounds[0]
                $obProto = [string]$ob.type
                $srv = [string]$ob.server
                $sp = if ($ob.server_port) { "$($ob.server_port)" } elseif ($ob.server_ports) { ($ob.server_ports -join ',') } else { '' }
                $obEp = if ($srv -eq 'host.docker.internal') { "127.0.0.1:$sp" } elseif ($srv) { "${srv}:$sp" } else { '' }
            } catch { }
        }

        $pmode = if ($em['PROXY_MODE']) { $em['PROXY_MODE'] } elseif ($em['PROXY_NODE_URL']) { 'node' } elseif ($obProto -and $obProto -ne 'socks') { 'node' } else { 'port' }
        $pport = if ($em['PROXY_PORT']) { $em['PROXY_PORT'] } elseif ($obProto -eq 'socks' -and $obEp -match ':(\d+)$') { $Matches[1] } elseif ($prefix -eq 'goldcage-author') { '3066' } else { '7890' }
        $nurl  = [string]$em['PROXY_NODE_URL']
        $nlabel = ''
        if ($nurl -match '#(.+)$') {
            try { $nlabel = [Uri]::UnescapeDataString(($Matches[1] -replace '\+', ' ')) } catch { $nlabel = $Matches[1] }
        }
        $volName = if ($em['DATA_VOLUME']) { $em['DATA_VOLUME'] } elseif ($dinfo -and $dinfo.data_volume) { $dinfo.data_volume } elseif ($nm -eq 'default') { 'desktop_config' } else { "desktop-${nm}_config" }
        $usedVols[$volName] = $true

        $instList.Add([ordered]@{
            id                    = $nm
            name                  = $nm
            display_name          = $(if ($em['BOX_DISPLAY_NAME']) { [string]$em['BOX_DISPLAY_NAME'] } else { $nm })
            note                  = [string]$em['BOX_NOTE']
            project               = $(if ($dinfo) { $dinfo.project } else { $proj })
            is_external           = $false
            discovered_label      = $(if ($dinfo) { '已匹配本机既有环境' } else { '' })
            status                = $(if ($isUp) { 'running' } else { 'stopped' })
            desktop_port          = $prt
            url                   = "http://127.0.0.1:$prt"
            proxy_mode            = $pmode
            proxy_port            = $pport
            proxy_node_url        = $nurl
            proxy_node_url_masked = (Mask-NodeUrl $nurl)
            proxy_sub_node        = [string]$em['PROXY_SUB_NODE']
            outlet_proto          = $(if ($obProto) { $obProto } elseif ($pmode -eq 'port') { 'socks5' } else { 'node' })
            outlet_endpoint       = $obEp
            outlet_label          = $nlabel
            locked_ip             = $(if ($em['BOX_LOCKED_IP']) { $em['BOX_LOCKED_IP'] } elseif ($dinfo) { [string]$dinfo.ip } else { '' })
            country               = $(if ($em['BOX_COUNTRY'] -and $em['BOX_COUNTRY'] -ne 'auto') { $em['BOX_COUNTRY'] } elseif ($dinfo -and $dinfo.cc) { [string]$dinfo.cc } else { 'auto' })
            city                  = $(if ($em['BOX_CITY']) { $em['BOX_CITY'] } elseif ($dinfo) { [string]$dinfo.city } else { '' })
            timezone              = $(if ($em['BOX_TZ'] -and $em['BOX_TZ'] -ne 'auto') { $em['BOX_TZ'] } elseif ($dinfo -and $dinfo.tz) { [string]$dinfo.tz } else { 'auto' })
            lang                  = $(if ($em['BOX_LANG'] -and $em['BOX_LANG'] -ne 'auto') { $em['BOX_LANG'] } elseif ($dinfo -and $dinfo.lang) { [string]$dinfo.lang } else { 'auto' })
            hostname              = $(if ($em['BOX_HOSTNAME']) { $em['BOX_HOSTNAME'] } elseif ($dinfo) { [string]$dinfo.hostname } else { '' })
            hardware_model        = $(if ($dinfo) { [string]$dinfo.hw } else { '' })
            data_volume           = $volName
            hostrun_enabled       = ($em['HOSTRUN_ENABLED'] -ne '0')
            scale                 = $(if ($em['BOX_SCALE']) { $em['BOX_SCALE'] } else { '2' })
        })
    }

    $orphans = New-Object System.Collections.Generic.List[object]
    if ($dRun) {
        try {
            foreach ($v in @(docker volume ls --format '{{.Name}}' 2>$null)) {
                $vt = "$v".Trim()
                if ($vt -match '^(claudebox-home|desktop_config|goldcage-author-home|desktop-[A-Za-z0-9_\-]+_config|goldcage-author-[A-Za-z0-9_\-]+_config)$' -and -not $usedVols.ContainsKey($vt)) {
                    $orphans.Add($vt)
                }
            }
        } catch { }
    }

    return [ordered]@{
        ok             = $true
        os             = 'windows'
        project_prefix = $prefix
        author_mode    = $author
        docker         = [ordered]@{ running = $dRun; ncpu = $ncpu; mem_gb = $memGb; image_ready = $imgReady }
        summary        = [ordered]@{ total = $instList.Count; running = $runCnt; stopped = $stopCnt }
        orphan_volumes = $orphans.ToArray()
        instances      = $instList.ToArray()
    }
}

function Start-LauncherTask([string[]]$PsArgs) {
    $tid = "t_" + [DateTimeOffset]::UtcNow.ToUnixTimeSeconds() + "_" + (Get-Random -Minimum 1000 -Maximum 9999)
    $logFile  = Join-Path $TaskDir "$tid.log"
    $exitFile = Join-Path $TaskDir "$tid.exit"
    $runner   = Join-Path $TaskDir "$tid.ps1"
    $quoted   = ($PsArgs | ForEach-Object { "'" + ($_ -replace "'", "''") + "'" }) -join ' '
    $body = @(
        "[Console]::OutputEncoding = [Text.Encoding]::UTF8",
        "Set-Location '$($Root -replace "'", "''")'",
        "& powershell.exe -NoProfile -ExecutionPolicy Bypass $quoted *>&1 | Tee-Object -FilePath '$($logFile -replace "'", "''")'",
        "`$ec = `$LASTEXITCODE; if (`$null -eq `$ec) { `$ec = 0 }",
        "[IO.File]::WriteAllText('$($exitFile -replace "'", "''")', ""`$ec`n"")"
    ) -join "`r`n"
    [IO.File]::WriteAllText($runner, $body, [Text.Encoding]::UTF8)
    Start-Process -FilePath 'powershell.exe' -WindowStyle Hidden -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $runner + '"')) | Out-Null
    return $tid
}

function Send-HttpResponse($Stream, [string]$Status, [string]$ContentType, [byte[]]$BodyBytes) {
    $hdr = "HTTP/1.1 $Status`r`nContent-Type: $ContentType`r`nContent-Length: $($BodyBytes.Length)`r`nCache-Control: no-store`r`nX-Content-Type-Options: nosniff`r`nConnection: close`r`n`r`n"
    $hdrBytes = [Text.Encoding]::ASCII.GetBytes($hdr)
    $Stream.Write($hdrBytes, 0, $hdrBytes.Length)
    if ($BodyBytes.Length -gt 0) { $Stream.Write($BodyBytes, 0, $BodyBytes.Length) }
    $Stream.Flush()
}

function Send-JsonResponse($Stream, [string]$Status, $Obj) {
    $json = $Obj | ConvertTo-Json -Depth 12 -Compress
    Send-HttpResponse $Stream $Status 'application/json; charset=utf-8' ([Text.Encoding]::UTF8.GetBytes($json))
}

while ($true) {
    $client = $null
    try {
        $client = $Listener.AcceptTcpClient()
        $stream = $client.GetStream()
        $stream.ReadTimeout = 15000
        $ms = New-Object IO.MemoryStream
        $buf = New-Object byte[] 4096
        $headerEnd = -1
        while ($headerEnd -lt 0) {
            $n = $stream.Read($buf, 0, $buf.Length)
            if ($n -le 0) { break }
            $ms.Write($buf, 0, $n)
            if ($ms.Length -gt 65536) { break }
            $arr = $ms.ToArray()
            for ($i = 0; $i -le $arr.Length - 4; $i++) {
                if ($arr[$i] -eq 13 -and $arr[$i+1] -eq 10 -and $arr[$i+2] -eq 13 -and $arr[$i+3] -eq 10) {
                    $headerEnd = $i + 4; break
                }
            }
        }
        if ($headerEnd -lt 0) { $client.Close(); continue }
        $allBytes = $ms.ToArray()
        $hdrText = [Text.Encoding]::ASCII.GetString($allBytes, 0, $headerEnd)
        $hdrLines = $hdrText -split "`r`n"
        if ($hdrLines[0] -notmatch '^([A-Z]+)\s+(\S+)\s+HTTP/') { $client.Close(); continue }
        $method = $Matches[1]; $target = $Matches[2]
        $qIdx = $target.IndexOf('?')
        $path = if ($qIdx -ge 0) { $target.Substring(0, $qIdx) } else { $target }
        $qs   = if ($qIdx -ge 0) { $target.Substring($qIdx + 1) } else { '' }

        $headers = @{}
        for ($i = 1; $i -lt $hdrLines.Count; $i++) {
            $ci = $hdrLines[$i].IndexOf(':')
            if ($ci -gt 0) { $headers[$hdrLines[$i].Substring(0, $ci).Trim().ToLowerInvariant()] = $hdrLines[$i].Substring($ci + 1).Trim() }
        }
        $clen = if ($headers['content-length']) { [int]$headers['content-length'] } else { 0 }
        $alreadyBody = $allBytes.Length - $headerEnd
        while ($alreadyBody -lt $clen -and $clen -lt 1048576) {
            $n = $stream.Read($buf, 0, [Math]::Min($buf.Length, $clen - $alreadyBody))
            if ($n -le 0) { break }
            $ms.Write($buf, 0, $n)
            $alreadyBody += $n
        }
        if ($clen -lt 0 -or $clen -ge 1048576 -or $alreadyBody -lt $clen) { $client.Close(); continue }
        $finalBytes = $ms.ToArray()
        $bodyText = if ($clen -gt 0) { [Text.Encoding]::UTF8.GetString($finalBytes, $headerEnd, [Math]::Min($clen, $finalBytes.Length - $headerEnd)) } else { '' }

        if ($headers['host'] -notin @("127.0.0.1:$Port","localhost:$Port") -or
            ($headers['origin'] -and $headers['origin'] -ne "http://$($headers['host'])")) {
            Send-JsonResponse $stream '403 Forbidden' @{ ok = $false; error = 'Local launcher only' }
            $client.Close(); continue
        }
        if ($method -eq 'GET' -and $path -eq '/api/ping') {
            Send-JsonResponse $stream '200 OK' @{ ok = $true; pid = $PID }
            $client.Close(); continue
        }
        if ($method -eq 'GET' -and ($path -eq '/' -or $path -eq '/index.html')) {
            $html = [IO.File]::ReadAllText($UiHtmlPath, [Text.Encoding]::UTF8)
            $html = $html.Replace('<head>', "<head><script>window.__GC_TOKEN__=""$BootToken"";</script>")
            Send-HttpResponse $stream '200 OK' 'text/html; charset=utf-8' ([Text.Encoding]::UTF8.GetBytes($html))
            $client.Close(); continue
        }

        if ($headers['x-goldcage-token'] -cne $BootToken) {
            Send-JsonResponse $stream '403 Forbidden' @{ ok = $false; error = 'Invalid launcher token' }
            $client.Close(); continue
        }

        if ($method -eq 'GET' -and $path -eq '/api/state') {
            Send-JsonResponse $stream '200 OK' (Get-LauncherState)
            $client.Close(); continue
        }
        if ($method -eq 'GET' -and $path -eq '/api/task') {
            $tid = if ($qs -match '(?:^|&)id=([A-Za-z0-9_]+)') { $Matches[1] } else { '' }
            $lf = Join-Path $TaskDir "$tid.log"; $ef = Join-Path $TaskDir "$tid.exit"
            if (-not $tid -or -not (Test-Path -LiteralPath $lf)) {
                Send-JsonResponse $stream '200 OK' @{ ok = $false; error = '任务不存在' }
            } else {
                $lg = [IO.File]::ReadAllText($lf, [Text.Encoding]::UTF8)
                if (Test-Path -LiteralPath $ef) {
                    $ec = [int](([IO.File]::ReadAllText($ef)).Trim())
                    Send-JsonResponse $stream '200 OK' @{ ok = $true; running = $false; exit_code = $ec; log = $lg }
                } else {
                    Send-JsonResponse $stream '200 OK' @{ ok = $true; running = $true; exit_code = 0; log = $lg }
                }
            }
            $client.Close(); continue
        }

        if ($method -eq 'POST') {
            $jb = if ($bodyText) { $bodyText | ConvertFrom-Json } else { [pscustomobject]@{} }

            if ($path -in @('/api/action','/api/rename','/api/update-outlet','/api/adopt-volume')) {
                $key = if ($path -eq '/api/adopt-volume') { [string]$jb.name } else { [string]$jb.instance }
                if ($key -notmatch '^[a-z0-9][a-z0-9_-]*$' -or $key -in @('all','guest') -or
                    ($path -eq '/api/adopt-volume' -and ([string]$jb.volume -notmatch '^[a-z0-9][a-z0-9_.-]*$' -or
                     [string]$jb.volume -eq 'goldcage_guest_profile'))) {
                    Send-JsonResponse $stream '403 Forbidden' @{ok=$false; error='无效或保留的实例和数据卷'}
                    $client.Close(); continue
                }
                $targetDir = if ($key -eq 'default') { $Root } else { Join-Path $Root "instances\$key" }
                $targetEnv = Join-Path $targetDir '.env'
                if ((Test-Path -LiteralPath $targetDir) -and
                    (((Get-Item -LiteralPath $targetDir -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) -or
                     ((Read-EnvMap $targetEnv)['DATA_VOLUME'] -eq 'goldcage_guest_profile') -or
                     ((Read-EnvMap $targetEnv)['DESKTOP_PORT'] -eq '13001'))) {
                    Send-JsonResponse $stream '403 Forbidden' @{ok=$false; error='目标为链接或访客卷，拒绝操作'}
                    $client.Close(); continue
                }
            }
            if ($path -eq '/api/parse-sub') {
                $subTmp = Join-Path ([IO.Path]::GetTempPath()) ("gc-sub-" + [guid]::NewGuid().ToString('N') + ".txt")
                $curl = Join-Path $env:SystemRoot 'System32\curl.exe'
                & $curl -fsSL -m 12 -A 'sing-box/1.14' ([string]$jb.url) -o $subTmp 2>$null
                $lines = @(& powershell -NoProfile -ExecutionPolicy Bypass -File $RenderScript -Mode node -SubFile $subTmp -List 2>$null | Where-Object { $_ })
                Remove-Item -LiteralPath $subTmp -Force -ErrorAction SilentlyContinue
                if ($lines.Count -eq 0) {
                    Send-JsonResponse $stream '200 OK' @{ ok = $false; error = '无法拉取或解析该订阅链接' }
                } else {
                    $nodes = New-Object System.Collections.Generic.List[object]
                    foreach ($l in $lines) {
                        $p = $l -split "`t", 4
                        $nodes.Add(@{ index = $p[0]; proto = $p[1]; endpoint = $p[2]; name = $p[3] })
                    }
                    Send-JsonResponse $stream '200 OK' @{ ok = $true; nodes = $nodes.ToArray() }
                }
                $client.Close(); continue
            }

            if ($path -eq '/api/precheck') {
                $mode = [string]$jb.mode; $prt = [string]$jb.port; $nurl = [string]$jb.node_url; $subn = [string]$jb.sub_node
                $curl = Join-Path $env:SystemRoot 'System32\curl.exe'
                $testProxy = ''; $summary = ''; $bName = ''; $tmpMix = ''
                try {
                    if ($mode -eq 'node') {
                        $tmpMix = Join-Path ([IO.Path]::GetTempPath()) ("gc-pc-" + [guid]::NewGuid().ToString('N') + ".json")
                        $bp = 18940; while ($bp -lt 18995 -and (Test-LocalPort $bp)) { $bp++ }
                        if ($nurl -match '^(?i)https?://.+/.+') {
                            $stmp = "$tmpMix.sub"
                            & $curl -fsSL -m 12 -A 'sing-box/1.14' $nurl -o $stmp 2>$null
                            $sel = if ($subn) { $subn } else { '1' }
                            $sumRaw = (& powershell -NoProfile -ExecutionPolicy Bypass -File $RenderScript -Mode node -SubFile $stmp -Select $sel -MixedOnly 1080 -Out $tmpMix 2>$null) -join ''
                            Remove-Item -LiteralPath $stmp -Force -ErrorAction SilentlyContinue
                        } else {
                            $sumRaw = (& powershell -NoProfile -ExecutionPolicy Bypass -File $RenderScript -Mode node -Uri $nurl -MixedOnly 1080 -Out $tmpMix 2>$null) -join ''
                        }
                        if (-not $sumRaw) { throw '无法解析该节点或订阅链接' }
                        $sp = $sumRaw -split "`t", 3
                        $summary = "$($sp[2]) ($($sp[0]) · $($sp[1]))"
                        $bName = "goldcage-pc-$PID-" + (Get-Random -Minimum 1000 -Maximum 9999)
                        $mSrc = ($tmpMix -replace '\\', '/')
                        docker run -d --rm --name $bName --add-host "host.docker.internal:host-gateway" -p "127.0.0.1:${bp}:1080" -v "${mSrc}:/etc/sing-box/config.json:ro" ghcr.io/sagernet/sing-box:latest run -c /etc/sing-box/config.json *> $null
                        for ($w = 0; $w -lt 25; $w++) { if (Test-LocalPort $bp) { break }; Start-Sleep -Milliseconds 200 }
                        $testProxy = "127.0.0.1:$bp"
                    } else {
                        $cleanP = ($prt.Trim() -replace '^[A-Za-z0-9]+://', '').TrimEnd('/')
                        if ($cleanP -match '^(\d{1,5})$') { $testProxy = "127.0.0.1:$($Matches[1])"; $summary = "本机端口 $($Matches[1])" }
                        elseif ($cleanP -match '^([^:]+):(\d{1,5})$') { $h = $Matches[1]; if ($h -in @('localhost','host.docker.internal')) { $h = '127.0.0.1' }; $testProxy = "${h}:$($Matches[2])"; $summary = $testProxy }
                        else { throw '端口格式无效' }
                    }
                    $code = & $curl -s -o NUL -m 9 -w '%{http_code}' --socks5-hostname $testProxy 'https://www.gstatic.com/generate_204' 2>$null
                    if ($code -ne '204') { throw '隧道连接超时或端口未连通' }
                    $gRaw = (& $curl -fsSL -m 6 --socks5-hostname $testProxy 'https://ipinfo.io/json' 2>$null) -join "`n"
                    if (-not $gRaw) { $gRaw = (& $curl -fsSL -m 6 --socks5-hostname $testProxy 'https://get.geojs.io/v1/ip/geo.json' 2>$null) -join "`n" }
                    $go = $gRaw | ConvertFrom-Json
                    $ip = [string]$go.ip
                    $cc = (if ($go.country -and $go.country.Length -eq 2) { [string]$go.country } else { [string]$go.country_code }).ToUpperInvariant()
                    $tz = [string]$go.timezone
                    $ct = if ($go.city -and $go.region -and $go.city -ne $go.region) { "$($go.city), $($go.region)" } else { [string]$go.city }
                    $unsup = ($cc -in @('CN','HK','MO','RU','BY','IR','KP','CU','SY','VE','MM','AF'))
                    $lang = if ($cc -in @('US','GB','SG','AU','CA','HK','IE','NZ')) { "en_${cc}.UTF-8" } elseif ($tz -match '^Europe/') { 'en_GB.UTF-8' } else { 'en_US.UTF-8' }
                    Send-JsonResponse $stream '200 OK' @{
                        ok = $true; reachable = $true; summary = $summary; ip = $ip; country = $cc; country_cn = $cc;
                        city = $ct; timezone = $tz; lang = $lang; claude_supported = (-not $unsup)
                    }
                } catch {
                    Send-JsonResponse $stream '200 OK' @{ ok = $false; reachable = $false; error = $_.Exception.Message }
                } finally {
                    if ($bName) { try { docker rm -f $bName *> $null } catch { } }
                    if ($tmpMix) { Remove-Item -LiteralPath $tmpMix -Force -ErrorAction SilentlyContinue }
                }
                $client.Close(); continue
            }

            if ($path -eq '/api/adopt-volume') {
                $vol = [string]$jb.volume; $nm = [string]$jb.name
                $live = Get-LauncherState
                if ($live.orphan_volumes -cnotcontains $vol -or
                    ($nm -ne 'default' -and (Test-Path -LiteralPath $targetDir)) -or
                    ($nm -eq 'default' -and ((Read-EnvMap $targetEnv)['DATA_DIR'] -or
                     (docker ps -aq --filter 'label=com.docker.compose.project=goldcage' 2>$null)))) {
                    Send-JsonResponse $stream '200 OK' @{ ok = $false; error = '该卷已在使用或实例已存在，请刷新列表并核对实例名称。' }
                    $client.Close(); continue
                }
                if ($nm -eq 'default') {
                    Write-EnvKey (Join-Path $Root '.env') 'DATA_VOLUME' $vol
                    Write-EnvKey (Join-Path $Root '.env') 'BOX_NOTE' "认领自历史数据卷 $vol"
                } else {
                    $dir = Join-Path $Root "instances\$nm"
                    $freePort = 3101
                    while ($freePort -eq 13001 -or $freePort -in $live.instances.desktop_port -or (Test-LocalPort $freePort)) { $freePort++ }
                    New-Item -ItemType Directory -Path $dir -ErrorAction Stop | Out-Null
                    Copy-Item -LiteralPath (Join-Path $Root '.env') -Destination (Join-Path $dir '.env') -Force
                    $baseSb = if (Test-Path -LiteralPath (Join-Path $Root 'proxy\sing-box.json')) { Join-Path $Root 'proxy\sing-box.json' } else { Join-Path $Root 'proxy\sing-box.json.example' }
                    Copy-Item -LiteralPath $baseSb -Destination (Join-Path $dir 'sing-box.json') -Force
                    Write-EnvKey (Join-Path $dir '.env') 'DATA_DIR' ''
                    Write-EnvKey (Join-Path $dir '.env') 'DATA_VOLUME' $vol
                    Write-EnvKey (Join-Path $dir '.env') 'SINGBOX_CONFIG' "./instances/$nm/sing-box.json"
                    Write-EnvKey (Join-Path $dir '.env') 'DESKTOP_PORT' "$freePort"
                    Write-EnvKey (Join-Path $dir '.env') 'BOX_NOTE' "认领自历史数据卷 $vol"
                }
                Send-JsonResponse $stream '200 OK' @{ ok = $true }
                $client.Close(); continue
            }

            if ($path -eq '/api/rename') {
                $inst = [string]$jb.instance
                $disp = ([string]$jb.display_name).Trim()
                if (-not $disp) {
                    Send-JsonResponse $stream '200 OK' @{ ok = $false; error = '环境名称不能为空' }
                } else {
                    $ef = if ($inst -eq 'default') { Join-Path $Root '.env' } else { Join-Path $Root "instances\$inst\.env" }
                    Write-EnvKey $ef 'BOX_DISPLAY_NAME' $disp
                    if ($null -ne $jb.note) { Write-EnvKey $ef 'BOX_NOTE' ([string]$jb.note) }
                    Send-JsonResponse $stream '200 OK' @{ ok = $true; display_name = $disp }
                }
                $client.Close(); continue
            }

            if ($path -eq '/api/create') {
                $rawTitle = if ($jb.display_name) { ([string]$jb.display_name).Trim() } else { ([string]$jb.name).Trim() }
                $nm = $rawTitle
                if ($nm -notmatch '^[a-z0-9][a-z0-9\-]*$' -or $nm -in @('default', 'all', 'guest') -or (Test-Path -LiteralPath (Join-Path $Root "instances\$nm"))) {
                    $idx = 2
                    while (Test-Path -LiteralPath (Join-Path $Root "instances\env-$idx")) { $idx++ }
                    $nm = "env-$idx"
                }
                $tArgs = @('-File', $GoldCagePs1, '-Action', 'new-instance', '-Instance', $nm, '-Auto')
                if (-not $jb.hostrun) { $tArgs += '-PureIsolation' }
                if ($jb.mode -eq 'node') {
                    $tArgs += @('-Node', [string]$jb.node_url)
                    if ($jb.sub_node) { $tArgs += @('-SubNode', [string]$jb.sub_node) }
                } else {
                    $tArgs += @('-Proxy', [string]$jb.port)
                }
                $tid = Start-LauncherTask $tArgs
                Start-Sleep -Milliseconds 700
                $ef = Join-Path $Root "instances\$nm\.env"
                if (Test-Path -LiteralPath $ef) {
                    Write-EnvKey $ef 'BOX_DISPLAY_NAME' $rawTitle
                    if ($jb.note) { Write-EnvKey $ef 'BOX_NOTE' ([string]$jb.note) }
                }
                Send-JsonResponse $stream '200 OK' @{ ok = $true; name = $nm; display_name = $rawTitle; task_id = $tid }
                $client.Close(); continue
            }

            if ($path -eq '/api/update-outlet') {
                $inst = [string]$jb.instance
                $ef = if ($inst -eq 'default') { Join-Path $Root '.env' } else { Join-Path $Root "instances\$inst\.env" }
                if ($jb.display_name) { Write-EnvKey $ef 'BOX_DISPLAY_NAME' ([string]$jb.display_name).Trim() }
                Write-EnvKey $ef 'BOX_NOTE' ([string]$jb.note)
                if ($jb.mode -eq 'node') {
                    Write-EnvKey $ef 'PROXY_MODE' 'node'
                    Write-EnvKey $ef 'PROXY_NODE_URL' ([string]$jb.node_url)
                    Write-EnvKey $ef 'PROXY_SUB_NODE' ([string]$jb.sub_node)
                    Write-EnvKey $ef 'PROXY_URL' ''
                } else {
                    Write-EnvKey $ef 'PROXY_MODE' 'port'
                    Write-EnvKey $ef 'PROXY_PORT' ([string]$jb.port)
                    Write-EnvKey $ef 'PROXY_NODE_URL' ''
                    Write-EnvKey $ef 'PROXY_SUB_NODE' ''
                }
                $em = Read-EnvMap $ef
                $sbRel = if ($em['SINGBOX_CONFIG']) { $em['SINGBOX_CONFIG'] } elseif ($inst -eq 'default') { './proxy/sing-box.json' } else { "./instances/$inst/sing-box.json" }
                $apFile = Join-Path (Split-Path -Parent (Join-Path $Root (($sbRel -replace '^\./','') -replace '/','\'))) '.proxy-applied'
                Remove-Item -LiteralPath $apFile -Force -ErrorAction SilentlyContinue
                $tid = Start-LauncherTask @('-File', $GoldCagePs1, '-Action', 'start', '-Instance', $inst, '-Auto')
                Send-JsonResponse $stream '200 OK' @{ ok = $true; task_id = $tid }
                $client.Close(); continue
            }

            if ($path -eq '/api/action') {
                $inst = [string]$jb.instance; $act = [string]$jb.action; $same = [bool]$jb.same_window
                $prefix = Get-ProjectPrefix
                $proj = if ($inst -eq 'default') { $prefix } else { "$prefix-$inst" }
                $ef = if ($inst -eq 'default') { Join-Path $Root '.env' } else { Join-Path $Root "instances\$inst\.env" }
                $em = Read-EnvMap $ef
                $prt = if ($em['DESKTOP_PORT']) { $em['DESKTOP_PORT'] } elseif ($prefix -eq 'goldcage-author') { '3317' } else { '3000' }

                if ($act -eq 'start') {
                    $tid = Start-LauncherTask @('-File', $GoldCagePs1, '-Action', 'start', '-Instance', $inst, '-Auto')
                    Send-JsonResponse $stream '200 OK' @{ ok = $true; task_id = $tid }
                } elseif ($act -eq 'stop') {
                    & docker compose -p $proj --env-file $ef -f compose.yaml stop *> $null
                    Send-JsonResponse $stream '200 OK' @{ ok = $true }
                } elseif ($act -eq 'open') {
                    $raw = (& docker compose -p $proj --env-file $ef -f compose.yaml exec -T desktop curl -fsSL -m 5 'https://ipinfo.io/json' 2>$null) -join "`n"
                    if ($raw) {
                        $go = $raw | ConvertFrom-Json
                        $ip = [string]$go.ip; $cc = ([string]$go.country).ToUpperInvariant(); $tz = [string]$go.timezone; $ct = [string]$go.city
                        $locked = [string]$em['BOX_LOCKED_IP']
                        if ($cc -in @('CN','HK','MO','RU','BY','IR','KP','CU','SY','VE','MM','AF')) {
                            Send-JsonResponse $stream '200 OK' @{ ok = $true; blocked = $true; reason = 'unsupported_region'; url = "http://127.0.0.1:$prt"; locked_ip = $locked; current_ip = $ip; current_country = $cc; current_city = $ct; current_tz = $tz }
                        } elseif ($locked -and $ip -and $ip -ne $locked) {
                            Send-JsonResponse $stream '200 OK' @{ ok = $true; blocked = $true; reason = 'ip_changed'; url = "http://127.0.0.1:$prt"; locked_ip = $locked; current_ip = $ip; current_country = $cc; current_city = $ct; current_tz = $tz }
                        } else {
                            Send-JsonResponse $stream '200 OK' @{ ok = $true; opened = $true; url = "http://127.0.0.1:$prt" }
                        }
                    } else {
                        Send-JsonResponse $stream '200 OK' @{ ok = $true; opened = $true; url = "http://127.0.0.1:$prt" }
                    }
                } elseif ($act -eq 'accept-ip-and-open') {
                    if ($jb.new_ip -and ([string]$jb.country) -notin @('CN','HK','MO','RU','BY','IR','KP','CU','SY','VE','MM','AF')) {
                        Write-EnvKey $ef 'BOX_LOCKED_IP' ([string]$jb.new_ip)
                    }
                    Send-JsonResponse $stream '200 OK' @{ ok = $true; opened = $true; url = "http://127.0.0.1:$prt" }
                } elseif ($act -eq 'claude-terminal') {
                    Start-Process -FilePath 'powershell.exe' -ArgumentList @('-NoExit', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $GoldCagePs1 + '"'), '-Action', 'claude', '-Instance', $inst) | Out-Null
                    Send-JsonResponse $stream '200 OK' @{ ok = $true }
                } elseif ($act -eq 'box-check') {
                    $out = (& docker compose -p $proj --env-file $ef -f compose.yaml exec -T -u root desktop /usr/local/bin/box-check 2>&1) -join "`n"
                    Send-JsonResponse $stream '200 OK' @{ ok = $true; output = $out }
                } elseif ($act -eq 'delete') {
                    if ($inst -eq 'default' -or -not (Test-Path -LiteralPath $ef -PathType Leaf) -or ([string]$jb.confirm_name) -ne $inst) {
                        Send-JsonResponse $stream '200 OK' @{ ok = $false; error = '环境名确认不一致' }
                    } else {
                        & docker compose -p $proj --env-file $ef -f compose.yaml down *> $null
                        if ($em['DATA_VOLUME']) { docker volume rm $em['DATA_VOLUME'] *> $null }
                        Remove-Item -LiteralPath (Join-Path $Root "instances\$inst") -Recurse -Force -ErrorAction SilentlyContinue
                        Send-JsonResponse $stream '200 OK' @{ ok = $true }
                    }
                }
                $client.Close(); continue
            }
        }

        Send-JsonResponse $stream '404 Not Found' @{ ok = $false; error = 'Not found' }
        $client.Close()
    } catch {
        if ($client) { try { $client.Close() } catch { } }
    }
}
