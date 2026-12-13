# GoldCage Windows 控制脚本（由 start.bat / config.bat 调用）
#   -Action start  ：启动（第一次运行、或保存的目录在这台电脑上不存在时询问目录）
#   -Action config ：重新设置目录，然后重启
#   修订：qGfMmHo-LjKCFXmV22SXjxnX
param([ValidateSet('start', 'config')][string]$Action = 'start')

$ErrorActionPreference = 'Continue'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$Root = Split-Path -Parent $PSScriptRoot
Set-Location $Root
$EnvFile = Join-Path $Root '.env'

function Fail($msg) {
    Write-Host ""
    Write-Host "✗ $msg" -ForegroundColor Red
    Read-Host "按回车关闭" | Out-Null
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

function Ask-Dir([string]$Key, [string]$Desc, [string]$Default, [bool]$AllowEmpty, [bool]$Force) {
    $cur = Get-EnvValue $Key
    $curExists = ($cur) -and (Test-Path -LiteralPath $cur -PathType Container)
    $curIsInternal = ($null -ne $cur) -and ($cur -eq '') -and $AllowEmpty

    if (-not $Force) {
        if ($curExists -or $curIsInternal) { return }
    }

    $keep = $Default
    if ($curExists) { $keep = $cur }
    elseif ($curIsInternal) { $keep = '-' }

    while ($true) {
        Write-Host ""
        Write-Host "【$Desc】" -ForegroundColor Cyan
        if ($keep -eq '-') { Write-Host "  直接回车使用：Docker 内部存储" } else { Write-Host "  直接回车使用：$keep" }
        if ($AllowEmpty) { Write-Host "  输入 - 表示不放在真机，存在 Docker 内部存储里" }
        Write-Host "  也可以把文件夹直接拖进这个窗口"
        $ans = Clean-Path (Read-Host "  请输入目录路径")
        if ($ans -eq '') { $ans = $keep }

        if ($ans -eq '-' -and $AllowEmpty) {
            Set-EnvValue $Key ''
            Write-Host "  已设置：Docker 内部存储" -ForegroundColor Green
            return
        }
        if ($ans -notmatch '^[A-Za-z]:/.+') {
            Write-Host "  ✗ 请输入完整路径，例如 D:/goldcage/data（不能直接用盘符根目录）" -ForegroundColor Yellow
            continue
        }
        $user = $env:USERNAME
        $profileDir = ($env:USERPROFILE -replace '\\', '/')
        if (($ans -like "$profileDir*") -or ($user -and $ans -match "/$([regex]::Escape($user))(/|$)")) {
            Write-Host "  ⚠ 这个路径里含有本机用户名（$user），容器里能看到挂载路径，用户名会因此暴露。" -ForegroundColor Yellow
            $yn = Read-Host "  仍然使用？(y/N)"
            if ($yn -notmatch '^[yY]') { continue }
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

function Setup-Dirs([bool]$Force) {
    Write-Host "  说明：Windows 上把用户数据放在真机文件夹，可能出现 SSH 私钥权限报错、Chrome 偶尔变慢；" -ForegroundColor DarkGray
    Write-Host "        放在 Docker 内部存储最稳定（会占用 Docker 虚拟磁盘 1-2 GB）。" -ForegroundColor DarkGray
    Ask-Dir 'DATA_DIR' '用户数据目录（Chrome 资料、Claude 登录状态，里面有登录凭证）' '-' $true $Force
}

# ---------- 启动 ----------
function Start-Box {
    Setup-Dirs $false
    $d = Get-EnvValue 'DATA_DIR'
    Write-Host ""
    if ($d) { Write-Host "数据目录：$d" } else { Write-Host "数据目录：（Docker 内部存储）" }

    docker info *> $null
    if ($LASTEXITCODE -ne 0) {
        Write-Host "正在启动 Docker Desktop..."
        $exe = Join-Path $env:ProgramFiles 'Docker\Docker\Docker Desktop.exe'
        if (Test-Path $exe) { Start-Process $exe }
        for ($i = 0; $i -lt 60; $i++) {
            Start-Sleep -Seconds 2
            docker info *> $null
            if ($LASTEXITCODE -eq 0) { break }
        }
        docker info *> $null
        if ($LASTEXITCODE -ne 0) { Fail "Docker 没有启动成功，请手动打开 Docker Desktop 后重试" }
    }

    # 每台安装独立的主机名和数据卷名：缺失或还是旧版本固定默认值时生成，之后保持不变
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
    docker volume create $vol *> $null

    Write-Host "检查镜像更新..."
    docker compose pull --ignore-buildable -q *> $null
    docker compose build -q
    if ($LASTEXITCODE -ne 0) { Fail "镜像构建失败，请根据上面的报错排查，或附上这段输出到项目 Issue 反馈" }

    # Docker 虚拟机里有 DMI 硬件信息时，启用伪造覆盖层
    Remove-Item -LiteralPath (Join-Path $Root 'compose.override.yaml') -ErrorAction SilentlyContinue
    docker compose run --rm --no-deps -T --entrypoint test desktop -d /sys/devices/virtual/dmi/id *> $null
    if ($LASTEXITCODE -eq 0) { Copy-Item (Join-Path $Root 'compose.dmi.yaml') (Join-Path $Root 'compose.override.yaml') -Force }

    # 项目改名前（ClaudeBox）的旧容器属于 compose 项目 claudebox：先移除，否则会抢同一个端口（数据卷保留）
    $legacy = docker ps -aq --filter label=com.docker.compose.project=claudebox
    if ($legacy) { docker compose -p claudebox down *> $null }

    docker compose up -d
    if ($LASTEXITCODE -ne 0) { Fail "启动失败，请根据上面的报错排查，或附上这段输出到项目 Issue 反馈" }

    $port = Get-EnvValue 'DESKTOP_PORT'; if (-not $port) { $port = '3000' }
    $url = "http://127.0.0.1:$port"
    Write-Host "等待桌面就绪..."
    for ($i = 0; $i -lt 60; $i++) {
        try { Invoke-WebRequest -UseBasicParsing -TimeoutSec 2 $url | Out-Null; break } catch { Start-Sleep -Seconds 2 }
    }
    Start-Process $url
    Write-Host "GoldCage 已启动：$url（建议用 Chrome 或 Edge 打开，剪贴板才能双向使用）" -ForegroundColor Green
    # 署名声明：GoldCage 由 jidouqie 免费提供（抖音「吉豆茄」）；作者自用（LICENSE_KEY 哈希匹配）时不显示
    $k = Get-EnvValue 'LICENSE_KEY'
    $kh = ''
    if ($k) { $kh = -join ([Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes($k)) | ForEach-Object { $_.ToString('x2') }) }
    if ($kh -ne '2f1792f6f93acdbae1c68d219296b179a6f3851d2bb3b49c6e14f055606a66d7') {
        Write-Host ""
        Write-Host " GoldCage 金丝笼 · 免费、源码公开的 Claude 隔离桌面方案" -ForegroundColor Yellow
        Write-Host " 作者 jidouqie · 欢迎抖音关注「吉豆茄」" -ForegroundColor Yellow
        Write-Host " 源码：https://github.com/jidouqie/goldcage" -ForegroundColor Yellow
    }
    Start-Sleep -Seconds 5
}

# 首次使用（例如刚克隆开源仓库）：从 .example 模板生成本机配置，并询问宿主机上游代理端口
$Example = Join-Path $Root '.env.example'
if (-not (Test-Path -LiteralPath $EnvFile) -and (Test-Path -LiteralPath $Example)) {
    Copy-Item -LiteralPath $Example -Destination $EnvFile
}
$SingBox = Join-Path $Root 'proxy/sing-box.json'
$SingBoxExample = Join-Path $Root 'proxy/sing-box.json.example'
if (-not (Test-Path -LiteralPath $SingBox) -and (Test-Path -LiteralPath $SingBoxExample)) {
    Write-Host ""
    Write-Host "【首次配置：宿主机上游代理端口】" -ForegroundColor Cyan
    Write-Host "  容器全部流量会通过 sing-box 透明网关转发到宿主机 SOCKS5 全局代理端口。"
    $port = (Read-Host "  请输入宿主机代理端口（直接回车默认 7890）").Trim()
    if ($port -notmatch '^[0-9]+$') { $port = '7890' }
    $json = [IO.File]::ReadAllText($SingBoxExample) -replace '"server_port": [0-9]+', ('"server_port": ' + $port)
    [IO.File]::WriteAllText($SingBox, $json, (New-Object Text.UTF8Encoding($false)))
    if (Test-Path -LiteralPath $EnvFile) { Set-EnvValue 'PROXY_URL' "http://host.docker.internal:$port" }
    Write-Host "  已写入上游代理端口：$port" -ForegroundColor Green
}
if (-not (Test-Path -LiteralPath $EnvFile)) { Fail "找不到 .env 配置文件，也没有 .env.example 模板，请确认项目文件完整" }

if ($Action -eq 'config') {
    Setup-Dirs $true
    Write-Host ""
    Write-Host "提示：数据目录改了以后，之前的登录状态不会自动搬过去，需要重新登录（或者自己把旧目录里的文件拷过去）。"
    $yn = Read-Host "现在重启 GoldCage 让新目录生效？(Y/n)"
    if ($yn -match '^[nN]') { exit 0 }
    docker compose down *> $null
}
Start-Box
