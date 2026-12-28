# GoldCage Windows 控制脚本（由 start.bat / config.bat / rebuild.bat / hostrun.bat / claude.bat 调用）
#   -Action start  ：已在运行就直接检查宿主机互通并打开窗口；否则启动（首次自动配置共享目录并打通宿主机 SSH / hostrun）
#   -Action claude ：直接在本机原生终端启动容器内的官方 Claude Code CLI（无需打开网页远程桌面）
#   -Action shell  ：直接在本机原生终端进入容器内清洗过环境变量的交互式 bash
#   -Action config ：重新设置数据目录与宿主机共享目录 / hostrun 开关，然后重启
#   -Action rebuild：拉取最新的基础镜像并重建桌面镜像，然后重启（由 rebuild.bat 调用）
#   -Action hostrun：一键开启/修复 Windows OpenSSH Server、授权容器公钥并刷新 hostrun（由 hostrun.bat 调用）
#   修订：qGfMmHo-LjKCFXmV22SXjxnX
param(
    [ValidateSet('start', 'config', 'rebuild', 'hostrun', 'claude', 'shell')][string]$Action = 'start',
    [switch]$Auto,
    [string]$Proxy = '',
    [switch]$PureIsolation,
    [Parameter(ValueFromRemainingArguments = $true)][string[]]$PassArgs = @()
)

$ErrorActionPreference = 'Continue'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$CallerPwd = (Get-Location).Path
$Root = Split-Path -Parent $PSScriptRoot
Set-Location $Root
$EnvFile = Join-Path $Root '.env'

function Invoke-Compose {
    $files = @('-f', 'compose.yaml')
    if (Test-Path -LiteralPath (Join-Path $Root 'compose.override.yaml')) { $files += @('-f', 'compose.override.yaml') }
    if (Test-Path -LiteralPath (Join-Path $Root 'compose.custom.yaml'))   { $files += @('-f', 'compose.custom.yaml') }
    & docker compose @files @args
}

function Fail($msg) {
    Write-Host ""
    Write-Host "✗ $msg" -ForegroundColor Red
    if (-not $Auto) { Read-Host "按回车关闭" | Out-Null }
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
    Write-Host "  开启后自动启用 Windows 自带 OpenSSH 并打通容器到真机的免密 SSH："
    Write-Host "  · 编译、独显转码（ffmpeg）、全局工具和 Skill 都交回真机满血运行（大脑在笼子，身体在真机）"
    Write-Host "  · 自动映射真机的 ~/.agents/skills、桌面、下载和代码目录到容器 /skills 与 /workspace/*"
    Write-Host "  （注：开启后容器对真机有完整命令权限；若需要完全不碰真机的纯隔离模式，请输入 n）" -ForegroundColor DarkGray
    $ans = Read-Host "  是否开启宿主机互通？(Y/n，直接回车默认开启)"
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
    Ask-Dir 'CODE_DIR' '宿主机代码工作目录（容器内挂载为 /workspace/code，供 Claude 与 hostrun 直接读写编译）' $defCode $true $Force $codeNote $false

    Write-Host "  ✓ 共享目录映射已就绪：" -ForegroundColor Green
    Write-Host "    /skills              ⇔ $(Get-EnvValue 'SKILLS_DIR')"
    if (Get-EnvValue 'DESKTOP_DIR')   { Write-Host "    /workspace/Desktop   ⇔ $(Get-EnvValue 'DESKTOP_DIR')" }
    if (Get-EnvValue 'DOWNLOADS_DIR') { Write-Host "    /workspace/Downloads ⇔ $(Get-EnvValue 'DOWNLOADS_DIR')" }
    if (Get-EnvValue 'CODE_DIR')      { Write-Host "    /workspace/code      ⇔ $(Get-EnvValue 'CODE_DIR')" }
}

function Setup-Dirs([bool]$Force) {
    if ($Auto) {
        if ($null -eq (Get-EnvValue 'DATA_DIR')) { Set-EnvValue 'DATA_DIR' '' }
        if ($PureIsolation -or (Get-EnvValue 'HOSTRUN_ENABLED') -eq '0') {
            Set-EnvValue 'HOSTRUN_ENABLED' '0'
            Set-EnvValue 'SKILLS_DIR' ''
            Set-EnvValue 'DESKTOP_DIR' ''
            Set-EnvValue 'DOWNLOADS_DIR' ''
            Set-EnvValue 'CODE_DIR' ''
            Write-Host "  ✓ 自动配置：纯隔离模式（HOSTRUN_ENABLED=0）" -ForegroundColor Green
        } else {
            Set-EnvValue 'HOSTRUN_ENABLED' '1'
            $profileNorm = ($env:USERPROFILE -replace '\\', '/').TrimEnd('/')
            $curSkills = Get-EnvValue 'SKILLS_DIR'
            $defSkills = if ($curSkills) { $curSkills } else { "$profileNorm/.agents/skills" }
            New-Item -ItemType Directory -Force -Path $defSkills -ErrorAction SilentlyContinue | Out-Null
            Set-EnvValue 'SKILLS_DIR' $defSkills
            if (-not (Get-EnvValue 'DESKTOP_DIR')) {
                $deskRaw = [Environment]::GetFolderPath('Desktop')
                if ($deskRaw -and (Test-Path -LiteralPath $deskRaw -PathType Container)) { Set-EnvValue 'DESKTOP_DIR' (($deskRaw -replace '\\', '/').TrimEnd('/')) }
            }
            if (-not (Get-EnvValue 'DOWNLOADS_DIR')) {
                $dlRaw = Join-Path $env:USERPROFILE 'Downloads'
                if (Test-Path -LiteralPath $dlRaw -PathType Container) { Set-EnvValue 'DOWNLOADS_DIR' (($dlRaw -replace '\\', '/').TrimEnd('/')) }
            }
            $curCode = Get-EnvValue 'CODE_DIR'
            $defCode = if ($curCode) { $curCode } elseif (Test-Path -LiteralPath 'D:\') { 'D:/code' } else { "$profileNorm/code" }
            New-Item -ItemType Directory -Force -Path $defCode -ErrorAction SilentlyContinue | Out-Null
            Set-EnvValue 'CODE_DIR' $defCode
            Write-Host "  ✓ 自动配置共享目录：/skills ⇔ $defSkills | /workspace/code ⇔ $defCode" -ForegroundColor Green
        }
        return
    }
    $note = @(
        '说明：Windows 上把用户数据放在真机文件夹，可能出现 SSH 私钥权限报错、Chrome 偶尔变慢；',
        '      放在 Docker 内部存储最稳定（会占用 Docker 虚拟磁盘 1-2 GB）。'
    )
    $hrCur = Get-EnvValue 'HOSTRUN_ENABLED'
    $warnData = ($hrCur -eq '0')
    Ask-Dir 'DATA_DIR' '用户数据目录（Chrome 资料、Claude 登录状态，建议直接回车放 Docker 内部存储）' '-' $true $Force $note $warnData
    Setup-HostrunDirs $Force
}

function Get-EnglishLangForRegion([string]$Country, [string]$Tz) {
    $cc = if ($Country) { $Country.Trim().ToUpperInvariant() } else { '' }
    if ($cc -eq 'UK') { $cc = 'GB' }
    if ($cc -in @('US','GB','SG','AU','CA','HK','IE','NZ','PH','ZA','DK','BW','SC','ZW')) {
        return "en_${cc}.UTF-8"
    }
    if ($Tz -match '^(Europe|Africa|Indian|Australia)/') { return 'en_GB.UTF-8' }
    if ($cc -in @('AT','DE','FR','NL','CH','BE','LU','SE','NO','FI','IT','ES','PT','PL','CZ','HU','RO','GR','IN','MY','TH','ID','VN','AE','IL','TR')) {
        return 'en_GB.UTF-8'
    }
    return 'en_US.UTF-8'
}

function Test-ClaudeUnsupportedCountry([string]$Country) {
    if (-not $Country) { return $false }
    $cc = $Country.Trim().ToUpperInvariant()
    return ($cc -in @('CN','HK','MO','RU','BY','IR','KP','CU','SY','VE','MM','AF','SD','SS','SO','LY','YE','ER','CF','CD','ML','NI'))
}

function Get-CountryCnName([string]$Country) {
    $map = @{
        'CN'='中国大陆'; 'HK'='中国香港'; 'MO'='中国澳门'; 'RU'='俄罗斯'; 'BY'='白俄罗斯';
        'IR'='伊朗'; 'KP'='朝鲜'; 'CU'='古巴'; 'SY'='叙利亚'; 'VE'='委内瑞拉'; 'MM'='缅甸'; 'AF'='阿富汗'
    }
    $cc = if ($Country) { $Country.Trim().ToUpperInvariant() } else { '' }
    if ($map.ContainsKey($cc)) { return $map[$cc] }
    return $cc
}

function Get-ConfiguredProxyAddr {
    $sb = Join-Path $Root 'proxy/sing-box.json'
    if (-not (Test-Path -LiteralPath $sb)) { return $null }
    try {
        $cfg = Get-Content -LiteralPath $sb -Raw -Encoding UTF8 | ConvertFrom-Json
        $out = $cfg.outbounds | Select-Object -First 1
        if (-not $out -or -not $out.server_port) { return $null }
        $h = [string]$out.server
        if (-not $h -or $h -eq 'host.docker.internal') { $h = '127.0.0.1' }
        return "${h}:$($out.server_port)"
    } catch { return $null }
}

function Stop-AndBlockStartup([string]$Message) {
    try {
        $cid = (Invoke-Compose ps -q desktop 2>$null)
        if ($cid) {
            Invoke-Compose stop desktop *> $null
            Write-Host "  （已同步暂停后台桌面容器，防止后台请求经未确认的出口发出；数据完全保留）" -ForegroundColor Yellow
        }
    } catch { }
    Fail $Message
}

function Test-ValidCityTz([string]$Tz) {
    if (-not $Tz) { return $false }
    $t = $Tz.Trim()
    if ($t -match '^(UTC|GMT|Universal|Zulu|Factory|localtime|Etc/|SystemV/)') { return $false }
    return ($t -match '^[A-Za-z_]+/[A-Za-z0-9_/\+\-]+$')
}

function Get-TzFromSubdivision([string]$Country, [string]$RegionName, [string]$City) {
    $cc = if ($Country) { $Country.Trim().ToUpperInvariant() } else { '' }
    $key = ("$City,$RegionName").ToLowerInvariant()
    switch ($cc) {
        'US' {
            if ($key -match 'honolulu|hawaii') { return 'Pacific/Honolulu' }
            if ($key -match 'anchorage|fairbanks|juneau|alaska') { return 'America/Anchorage' }
            if ($key -match 'phoenix|tucson|scottsdale|mesa|arizona') { return 'America/Phoenix' }
            if ($key -match 'denver|boulder|colorado|salt lake|utah|albuquerque|new mexico|boise|idaho|montana|wyoming') { return 'America/Denver' }
            if ($key -match 'chicago|illinois|dallas|richardson|plano|houston|austin|san antonio|texas|minneapolis|minnesota|st\. louis|kansas city|missouri|new orleans|louisiana|milwaukee|wisconsin|nashville|memphis|tennessee|oklahoma|iowa|arkansas|alabama|mississippi|nebraska') { return 'America/Chicago' }
            if ($key -match 'indianapolis|indiana') { return 'America/Indiana/Indianapolis' }
            if ($key -match 'detroit|michigan') { return 'America/Detroit' }
            if ($key -match 'new york|manhattan|brooklyn|buffalo|new jersey|newark|clifton|secaucus|piscataway|ashburn|reston|virginia|miami|orlando|tampa|jacksonville|florida|atlanta|georgia|boston|massachusetts|philadelphia|pittsburgh|pennsylvania|washington, d|district of columbia|charlotte|raleigh|north carolina|south carolina|columbus|cleveland|ohio|baltimore|maryland|connecticut|delaware|maine|new hampshire|rhode island|vermont|west virginia') { return 'America/New_York' }
            if ($key -match 'los angeles|san jose|san francisco|fremont|santa clara|sunnyvale|mountain view|palo alto|san diego|sacramento|irvine|california|seattle|spokane|washington|portland|hillsboro|oregon|las vegas|reno|nevada') { return 'America/Los_Angeles' }
        }
        'CA' {
            if ($key -match 'vancouver|victoria|british columbia') { return 'America/Vancouver' }
            if ($key -match 'calgary|edmonton|alberta') { return 'America/Edmonton' }
            if ($key -match 'regina|saskatoon|saskatchewan') { return 'America/Regina' }
            if ($key -match 'winnipeg|manitoba') { return 'America/Winnipeg' }
            if ($key -match 'halifax|nova scotia|new brunswick|prince edward') { return 'America/Halifax' }
            if ($key -match 'st\. john|newfoundland') { return 'America/St_Johns' }
            if ($key -match 'toronto|ottawa|ontario|montreal|quebec') { return 'America/Toronto' }
        }
        'AU' {
            if ($key -match 'perth|western australia') { return 'Australia/Perth' }
            if ($key -match 'brisbane|gold coast|queensland') { return 'Australia/Brisbane' }
            if ($key -match 'adelaide|south australia') { return 'Australia/Adelaide' }
            if ($key -match 'darwin|northern territory') { return 'Australia/Darwin' }
            if ($key -match 'hobart|tasmania') { return 'Australia/Hobart' }
            if ($key -match 'melbourne|victoria') { return 'Australia/Melbourne' }
            if ($key -match 'sydney|new south wales|canberra|capital territory') { return 'Australia/Sydney' }
        }
    }
    return ''
}

function Format-GeoCityLabel([string]$City, [string]$RegionName) {
    $c = if ($City) { ($City -replace '[''"`\\\$|;#\r\n]', '').Trim() } else { '' }
    $r = if ($RegionName) { ($RegionName -replace '[''"`\\\$|;#\r\n]', '').Trim() } else { '' }
    if ($c -and $r -and ($c -ne $r)) { return "$c, $r" }
    if ($c) { return $c }
    return $r
}

# 出口 IP 安全守卫与初始城市级时区永久锁定：
# 1) 首次构建/初始化时通过多源 GeoIP 识别代理出口 IP 实际所在的【具体城市】并匹配该城市所属 IANA 时区（语言保持纯英文），绝不按国家一刀切，且永久锁定不再变动；
# 2) 若出口 IP 属于 Claude 官方不支持地区（CN/HK/MO/RU 等），立即警告并阻断；
# 3) 后续每次启动/打开时，若检测到出口 IP 与上次锁定的 BOX_LOCKED_IP 不一致，先阻断启动并警告，用户确认接受风险后才打开（容器内部环境保持锁定不变）。
function Test-AndLockRegionIp {
    $curTz    = Get-EnvValue 'BOX_TZ'
    $curCc    = Get-EnvValue 'BOX_COUNTRY'
    $curCity  = Get-EnvValue 'BOX_CITY'
    $curLang  = Get-EnvValue 'BOX_LANG'
    $lockedIp = Get-EnvValue 'BOX_LOCKED_IP'

    $proxy = Get-ConfiguredProxyAddr
    $curl  = Join-Path $env:SystemRoot 'System32\curl.exe'
    $ip = ''; $cc = ''; $tz = ''; $cityLabel = ''
    if ($proxy -and (Test-Path -LiteralPath $curl)) {
        $cands = New-Object System.Collections.Generic.List[object]
        $sources = @(
            @{ id = 1; url = 'https://ipinfo.io/json' },
            @{ id = 2; url = 'https://ipwho.is/' },
            @{ id = 3; url = 'https://get.geojs.io/v1/ip/geo.json' }
        )
        foreach ($src in $sources) {
            try {
                $raw = (& $curl -fsSL -m 5 --socks5-hostname $proxy $src.url 2>$null) -join "`n"
                if (-not $raw) { continue }
                $obj = $raw | ConvertFrom-Json
                $sIp = ''; $sCc = ''; $sTz = ''; $sCity = ''; $sReg = ''
                if ($src.id -eq 1) {
                    $sIp = [string]$obj.ip; $sCc = [string]$obj.country; $sTz = [string]$obj.timezone; $sCity = [string]$obj.city; $sReg = [string]$obj.region
                } elseif ($src.id -eq 2) {
                    if ($obj.success -ne $true) { continue }
                    $sIp = [string]$obj.ip; $sCc = [string]$obj.country_code; $sTz = [string]$obj.timezone.id; $sCity = [string]$obj.city; $sReg = [string]$obj.region
                } else {
                    $sIp = [string]$obj.ip; $sCc = [string]$obj.country_code; $sTz = [string]$obj.timezone; $sCity = [string]$obj.city; $sReg = [string]$obj.region
                }
                if (-not $sIp -or -not $sCc) { continue }
                $sCc = $sCc.Trim().ToUpperInvariant()
                if ($sCc -eq 'UK') { $sCc = 'GB' }
                if ($sCc -notmatch '^[A-Z]{2}$') { continue }
                if (-not (Test-ValidCityTz $sTz)) {
                    $sTz = Get-TzFromSubdivision $sCc $sReg $sCity
                }
                if (-not (Test-ValidCityTz $sTz)) { continue }
                $cands.Add([pscustomobject]@{
                    Ip      = $sIp.Trim()
                    Cc      = $sCc
                    Tz      = $sTz.Trim()
                    Loc     = (Format-GeoCityLabel $sCity $sReg)
                    HasCity = (-not [string]::IsNullOrWhiteSpace($sCity))
                })
            } catch { }
        }

        if ($cands.Count -gt 0) {
            # 第一优先级：解析出了具体城市（HasCity=true）的候选里按 (国家+城市时区) 多数投票选出共识结果
            $best = $null; $bestVotes = 0
            foreach ($c in ($cands | Where-Object { $_.HasCity })) {
                $v = @($cands | Where-Object { $_.Cc -eq $c.Cc -and $_.Tz -eq $c.Tz }).Count
                if ($v -gt $bestVotes) { $bestVotes = $v; $best = $c }
            }
            if (-not $best) {
                foreach ($c in $cands) {
                    $v = @($cands | Where-Object { $_.Cc -eq $c.Cc -and $_.Tz -eq $c.Tz }).Count
                    if ($v -gt $bestVotes) { $bestVotes = $v; $best = $c }
                }
            }
            if ($best) {
                $ip = $best.Ip; $cc = $best.Cc; $tz = $best.Tz; $cityLabel = $best.Loc
            }
        }
    }

    if (-not $ip -or -not $cc -or -not $tz) {
        Write-Host ""
        Write-Host "  ⚠ 警告：未能通过代理探测到当前出口 IP（代理软件可能未启动、端口未通或节点超时）！" -ForegroundColor Yellow
        if ($Auto) { Stop-AndBlockStartup "无法验证代理出口 IP，已自动阻断启动" }
        $ans = Read-Host "  是否仍要强制继续启动？(y/N，直接回车取消并阻断)"
        if ($ans -notmatch '^[yY]') {
            Stop-AndBlockStartup "已阻断启动，请确认代理节点正常后再试"
        }
        return
    }

    $cc = $cc.Trim().ToUpperInvariant()
    if ($cc -eq 'UK') { $cc = 'GB' }
    $probedPlace = if ($cityLabel) { "$cityLabel, $cc" } else { $cc }
    $unsupported = Test-ClaudeUnsupportedCountry $cc

    if ($unsupported) {
        $cnName = Get-CountryCnName $cc
        Write-Host ""
        Write-Host "  🚨 严重警告：检测到当前代理出口 IP（$ip · $probedPlace $cnName）属于 Claude 官方不受支持的地区！" -ForegroundColor Red
        Write-Host "     （不支持地区含中国大陆 CN、香港 HK、澳门 MO、俄罗斯 RU 等，详见 anthropic.com/supported-countries）" -ForegroundColor Yellow
        Write-Host "     使用该出口极易导致无法登录或触发账号风控封禁（常见原因：选了香港节点，或代理未开全局模式导致分流直连）。" -ForegroundColor Yellow
        if ($Auto) { Stop-AndBlockStartup "检测到不受支持的代理出口地区（$cc），已自动阻断启动。请提醒用户切换至美国、新加坡、英国、日本、欧盟等受支持地区节点并开启全局模式" }
        $ans = (Read-Host "  已阻断本次启动。如你明确知晓并接受风险仍要强制打开，请输入 yes（直接回车取消）").Trim()
        if ($ans -ne 'yes') {
            Stop-AndBlockStartup "已取消启动。请切换至美国、新加坡、英国、日本、欧盟等受支持地区节点并开启全局模式后重试"
        }
    }

    # 情况 A：首次构建/初始化（环境尚未锁定）→ 按出口 IP 所在具体城市匹配城市时区与英文地区并永久锁定
    if (-not $curTz -or $curTz -eq 'auto') {
        $lang = Get-EnglishLangForRegion $cc $tz
        Set-EnvValue 'BOX_COUNTRY' $cc
        Set-EnvValue 'BOX_CITY' $cityLabel
        Set-EnvValue 'BOX_TZ' $tz
        Set-EnvValue 'BOX_LANG' $lang
        if (-not $unsupported) { Set-EnvValue 'BOX_LOCKED_IP' $ip }
        Write-Host "  ✓ 已按代理出口 IP 所在城市（$ip · $probedPlace）匹配并永久锁定环境：城市时区 $tz，地区/语言 $lang（纯英文，后续不再变动）" -ForegroundColor Green
        return
    }

    # 情况 B：环境已构建锁定 → 绝不修改 BOX_TZ / BOX_COUNTRY / BOX_LANG
    if (-not $curLang -or $curLang -eq 'auto') {
        $curLang = Get-EnglishLangForRegion $curCc $curTz
        Set-EnvValue 'BOX_LANG' $curLang
    }
    if (-not $curCc -or $curCc -eq 'auto') {
        $curCc = if ($curLang -match '^en_([A-Z]{2})\.') { $Matches[1] } else { 'US' }
        Set-EnvValue 'BOX_COUNTRY' $curCc
    }
    $lockedPlace = if ($curCity) { "$curCity, $curCc" } else { $curCc }

    if (-not $lockedIp) {
        if (($cc -ne $curCc) -or ($tz -ne $curTz)) {
            Write-Host ""
            Write-Host "  ⚠ 警告：当前代理出口位置（$ip · $probedPlace / $tz）与本实例锁定的环境（$lockedPlace / $curTz）不一致！" -ForegroundColor Yellow
            Write-Host "    （为保护账号指纹稳定，已构建好的容器内部环境 $curTz 不会被修改）" -ForegroundColor DarkGray
            if ($Auto) { Stop-AndBlockStartup "出口城市时区（$cc / $tz）与实例锁定环境（$curCc / $curTz）不一致，已自动阻断" }
            $ans = Read-Host "  是否接受此次出口风险并继续打开？(y/N，直接回车取消并阻断)"
            if ($ans -notmatch '^[yY]') {
                Stop-AndBlockStartup "已阻断启动。请切回 $lockedPlace（$curTz）代理节点后再启动"
            }
        } elseif (-not $curCity -and $cityLabel -and ($cc -eq $curCc) -and ($tz -eq $curTz)) {
            $curCity = $cityLabel
            Set-EnvValue 'BOX_CITY' $curCity
            $lockedPlace = "$curCity, $curCc"
        }
        if (-not $unsupported) { Set-EnvValue 'BOX_LOCKED_IP' $ip }
        Write-Host "  ✓ 代理出口校验通过并已锁定基准 IP：$ip（环境保持 $lockedPlace / $curTz / $curLang 不变）" -ForegroundColor Green
        return
    }

    if ($ip -ne $lockedIp) {
        Write-Host ""
        Write-Host "  ⚠ 警告：检测到代理出口 IP 已发生变化，已先阻断本次启动以保护账号安全！" -ForegroundColor Yellow
        Write-Host "    · 原锁定出口 IP：$lockedIp（锁定环境：$lockedPlace · $curTz · $curLang）" -ForegroundColor Cyan
        Write-Host "    · 当前新出口 IP：$ip（当前城市位置：$probedPlace · $tz）" -ForegroundColor Yellow
        Write-Host "    （注：若确认继续，容器内部已构建好的地区与城市时区 $curTz 仍将保持锁定不变）" -ForegroundColor DarkGray
        if ($Auto) { Stop-AndBlockStartup "代理出口 IP 已变化（$lockedIp → $ip），已自动阻断；请在终端交互确认或切回原节点" }
        $ans = Read-Host "  是否接受本次 IP 变更风险并继续打开？(y/N，直接回车取消并阻断)"
        if ($ans -notmatch '^[yY]') {
            Stop-AndBlockStartup "已阻断启动。请切回原代理节点（$lockedIp）后再重新启动"
        }
        if (-not $unsupported) { Set-EnvValue 'BOX_LOCKED_IP' $ip }
        Write-Host "  ✓ 已确认接受新出口 IP（$ip），容器环境保持 $lockedPlace / $curTz / $curLang 不变" -ForegroundColor Green
        return
    }

    if (-not $curCity -and $cityLabel -and ($cc -eq $curCc) -and ($tz -eq $curTz)) {
        $curCity = $cityLabel
        Set-EnvValue 'BOX_CITY' $curCity
        $lockedPlace = "$curCity, $curCc"
    }
    Write-Host "  ✓ 代理出口 IP 校验一致：$ip（$lockedPlace · $curTz）" -ForegroundColor Green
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
        Invoke-Compose exec -T -u abc desktop test -f /config/.config/claude-vm-hostrun/env *> $null
        if ($LASTEXITCODE -eq 0) {
            Invoke-Compose exec -T -u abc desktop ssh -n -o BatchMode=yes -o ConnectTimeout=3 host "echo ok" *> $null
            if ($LASTEXITCODE -eq 0) {
                Write-Host "  ✓ 宿主机 SSH 互通（hostrun）已就绪" -ForegroundColor Green
                return
            }
        }
    }

    Write-Host "正在自动打通 Windows 宿主机 SSH 互通（hostrun）..." -ForegroundColor Cyan
    for ($i = 0; $i -lt 30; $i++) {
        Invoke-Compose exec -T desktop id abc *> $null
        if ($LASTEXITCODE -eq 0) { break }
        Start-Sleep -Seconds 1
    }

    $pubLines = @(Invoke-Compose exec -T -u abc desktop /usr/local/bin/box-hostrun-setup --print-pubkey 2>$null)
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
        Invoke-Compose exec -T -u abc desktop ssh -n -o BatchMode=yes -o StrictHostKeyChecking=accept-new -o ConnectTimeout=4 -i /config/.ssh/id_host $probeTarget "echo ok" *> $null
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

    Invoke-Compose exec -T -u abc desktop /usr/local/bin/box-hostrun-setup --host-user $env:USERNAME @mapArgs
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

# 作者自用（.env 里 LICENSE_KEY 的 SHA-256 对得上）：不显示署名声明，也不在桌面放图标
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

# 桌面图标「GoldCage 金丝笼」：第一次启动成功后放一个，双击直接用浏览器的独立窗口打开桌面网页
# （Docker Desktop 开机自启、容器常驻后台，所以不经过脚本）。项目搬家、端口或浏览器变了会自动更新；
# 用户自己删掉后不再放回（.env 里记 DESKTOP_SHORTCUT=1）；作者自用时不放
function Update-DesktopShortcut([string]$url) {
    try {
        if (Test-AuthorMode) { return }
        $startBat = Join-Path $Root 'windows\start.bat'
        if (-not (Test-Path -LiteralPath $startBat)) { return }
        $desk = [Environment]::GetFolderPath('Desktop')
        if (-not $desk) { return }
        $lnk = Join-Path $desk 'GoldCage 金丝笼.lnk'
        $icon = Join-Path $Root 'docs\assets\favicon.ico'
        $browser = Get-Browser
        if (Test-Path -LiteralPath $icon) { $iconLoc = "$icon,0" } elseif ($browser) { $iconLoc = "$browser,0" } else { $iconLoc = "$env:SystemRoot\System32\shell32.dll,14" }
        $ws = New-Object -ComObject WScript.Shell
        $isNew = -not (Test-Path -LiteralPath $lnk)
        if (-not $isNew) {
            $cur = $ws.CreateShortcut($lnk)
            if ($cur.TargetPath -eq $startBat -and $cur.IconLocation -eq $iconLoc) { return }
        } elseif (Get-EnvValue 'DESKTOP_SHORTCUT') {
            return
        }
        $s = $ws.CreateShortcut($lnk)
        $s.TargetPath = $startBat
        $s.Arguments = ''
        $s.WorkingDirectory = $Root
        $s.IconLocation = $iconLoc
        $s.Description = '打开 GoldCage 隔离桌面'
        $s.Save()
        Set-EnvValue 'DESKTOP_SHORTCUT' '1'
        if ($isNew) { Write-Host "已在桌面放了「GoldCage 金丝笼」图标，以后双击它就能直接打开。" -ForegroundColor Green }
    } catch { }
}

function Check-DockerResources {
    try {
        $raw = (& docker info --format '{{.NCPU}}|{{.MemTotal}}' 2>$null)
        if ($raw -match '^([0-9]+)\|([0-9]+)$') {
            $ncpu = [int]$Matches[1]
            $memB = [int64]$Matches[2]
            $memGb = [math]::Round($memB / 1GB, 1)
            if ($ncpu -lt 4 -or $memB -lt 5800000000L) {
                Write-Host "  ⚠ 检测到 Docker (WSL 2) 当前仅可用 $ncpu 核 CPU / $memGb GB 内存，桌面画面与浏览器容易卡顿；" -ForegroundColor Yellow
                Write-Host "    建议参考 windows\wslconfig-example.txt 为 WSL 2 分配 6 核以上 CPU、8 GB 以上内存。" -ForegroundColor Yellow
            }
        }
    } catch { }
}

function Ensure-Docker {
    if (Get-Command docker -ErrorAction SilentlyContinue) {
        docker info *> $null
        if ($LASTEXITCODE -eq 0) { Check-DockerResources; return }
    }
    $exe = Join-Path $env:ProgramFiles 'Docker\Docker\Docker Desktop.exe'
    if (-not (Test-Path -LiteralPath $exe) -and -not (Get-Command docker -ErrorAction SilentlyContinue)) {
        Fail "未检测到 Docker Desktop，请先安装 Docker Desktop（https://www.docker.com/products/docker-desktop/）并开启 WSL 2 后重试"
    }
    Write-Host "正在启动 Docker Desktop..."
    if (Test-Path -LiteralPath $exe) { Start-Process $exe }
    for ($i = 0; $i -lt 60; $i++) {
        Start-Sleep -Seconds 2
        docker info *> $null
        if ($LASTEXITCODE -eq 0) { Check-DockerResources; return }
    }
    Fail "Docker 没有启动成功，请手动打开 Docker Desktop 后重试"
}

# 读取 Windows 真实屏幕物理分辨率与缩放比（通过 gdi32 GetDeviceCaps DESKTOPHORZRES / HORZRES 读取，
# 彻底规避 Win10 22H2 / Win11 下 PowerShell 控制台进程已被系统初始化为 DPI-Unaware 导致 SetProcessDPIAware / GetDpiForSystem 仍返回 96、
# 以及单屏缩放不写注册表 AppliedDPI 导致误判为 BOX_SCALE=1 发糊的问题）：
# 只要开启了 125% 及以上缩放（scale >= 1.15），或物理宽度 >= 2560（2K/4K 屏），一律默认使用 2x HiDPI 锐利渲染（配合浏览器平滑超采样）；
# 仅原生 100% 缩放的 1080p 及以下屏幕使用 1x（1:1 物理像素对齐）。
function Get-RecommendedBoxScale {
    try {
        if (-not ('GcDpi' -as [type])) {
            Add-Type -TypeDefinition @"
using System; using System.Runtime.InteropServices;
public static class GcDpi {
    [DllImport("user32.dll")] public static extern IntPtr GetDC(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern int ReleaseDC(IntPtr hWnd, IntPtr hDC);
    [DllImport("gdi32.dll")]  public static extern int GetDeviceCaps(IntPtr hdc, int nIndex);
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] public static extern uint GetDpiForSystem();
}
"@
        }
        $hdc = [GcDpi]::GetDC([IntPtr]::Zero)
        if ($hdc -ne [IntPtr]::Zero) {
            try {
                $logW  = [GcDpi]::GetDeviceCaps($hdc, 8)    # HORZRES（逻辑宽度，如 1080p@125% 为 1536）
                $physW = [GcDpi]::GetDeviceCaps($hdc, 118)  # DESKTOPHORZRES（真实物理像素宽度，不受进程 DPI 虚拟化影响）
                $logDpi = [GcDpi]::GetDeviceCaps($hdc, 88)  # LOGPIXELSX
                if ($physW -ge 2560) { return '2' }
                if ($logW -gt 0 -and $physW -gt 0 -and (($physW / [double]$logW) -ge 1.15)) { return '2' }
                if ($logDpi -ge 115) { return '2' }
            } finally {
                [void][GcDpi]::ReleaseDC([IntPtr]::Zero, $hdc)
            }
        }
        [void][GcDpi]::SetProcessDPIAware()
        $dpi = [int][GcDpi]::GetDpiForSystem()
        if ($dpi -ge 115) { return '2' }
        return '1'
    } catch {
        $regDpi = (Get-ItemProperty 'HKCU:\Control Panel\Desktop\WindowMetrics' -Name AppliedDPI -ErrorAction SilentlyContinue).AppliedDPI
        if ($regDpi -and $regDpi -ge 115) { return '2' }
        return '1'
    }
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
    docker volume create $vol *> $null
}

# ---------- 启动 ----------
function Start-Box([bool]$OpenBrowser = $true) {
    Setup-Dirs $false
    $d = Get-EnvValue 'DATA_DIR'
    Write-Host ""
    if ($d) { Write-Host "数据目录：$d" } else { Write-Host "数据目录：（Docker 内部存储）" }

    Ensure-Docker
    Ensure-Identity
    if ((Get-EnvValue 'BOX_SCALE') -eq '1' -and (Get-RecommendedBoxScale) -eq '2') {
        Write-Host "  💡 检测到当前 Windows 屏幕开启了高分屏/分数缩放（125%+），若觉得桌面字体发糊，可将 .env 中 BOX_SCALE=1 改为 BOX_SCALE=2 后重启容器。" -ForegroundColor Cyan
    }
    Test-AndLockRegionIp
    # 平时直接用本机已有的镜像启动，不检查更新（更新镜像请双击 windows\rebuild.bat）；只有第一次没有镜像时才构建
    $img = Get-EnvValue 'DESKTOP_IMAGE'; if (-not $img) { $img = 'goldcage-desktop:latest' }
    docker image inspect $img *> $null
    if ($LASTEXITCODE -ne 0) {
        Write-Host "第一次运行要下载并构建桌面镜像（约 6 GB），通常需要 10–30 分钟，请不要关闭这个窗口。" -ForegroundColor Yellow
        Invoke-Compose build
        if ($LASTEXITCODE -ne 0) { Fail "镜像构建失败，请根据上面的报错排查，或附上这段输出到项目 Issue 反馈" }
    }

    # Docker 虚拟机里有 DMI 硬件信息时，启用伪造覆盖层
    Remove-Item -LiteralPath (Join-Path $Root 'compose.override.yaml') -ErrorAction SilentlyContinue
    Invoke-Compose run --rm --no-deps -T --entrypoint test desktop -d /sys/devices/virtual/dmi/id *> $null
    if ($LASTEXITCODE -eq 0) { Copy-Item (Join-Path $Root 'compose.dmi.yaml') (Join-Path $Root 'compose.override.yaml') -Force }

    # 项目改名前（ClaudeBox）的旧容器属于 compose 项目 claudebox：先移除，否则会抢同一个端口（数据卷保留）
    $legacy = docker ps -aq --filter label=com.docker.compose.project=claudebox
    if ($legacy) { docker compose -p claudebox down *> $null }

    Invoke-Compose up -d
    if ($LASTEXITCODE -ne 0) { Fail "启动失败，请根据上面的报错排查，或附上这段输出到项目 Issue 反馈" }

    $port = Get-EnvValue 'DESKTOP_PORT'; if (-not $port) { $port = '3000' }
    $url = "http://127.0.0.1:$port"
    Write-Host "等待桌面就绪..."
    $t0 = Get-Date; $told = $false
    while (((Get-Date) - $t0).TotalMinutes -lt 5) {
        try { Invoke-WebRequest -UseBasicParsing -TimeoutSec 2 $url | Out-Null; break } catch { Start-Sleep -Seconds 2 }
        if (-not $told -and ((Get-Date) - $t0).TotalSeconds -gt 30) {
            Write-Host "（新数据卷第一次启动时，要在桌面里装好 Claude Code，网络慢时需要几分钟）" -ForegroundColor DarkGray
            $told = $true
        }
    }
    Ensure-Hostrun $false
    if ($OpenBrowser) {
        Open-Desktop $url
        Write-Host "GoldCage 已启动：$url（建议用 Chrome 或 Edge 打开，剪贴板才能双向使用）" -ForegroundColor Green
        Update-DesktopShortcut $url
    }
    # 署名声明：GoldCage 由 jidouqie 免费提供（抖音「吉豆茄」）；作者自用（LICENSE_KEY 哈希匹配）时不显示
    if (-not (Test-AuthorMode)) {
        Write-Host ""
        Write-Host " GoldCage 金丝笼（Windows 测试版）· 免费、源码公开的 Claude 隔离桌面方案" -ForegroundColor Yellow
        Write-Host " 作者 jidouqie · X / Bilibili / 抖音 / YouTube / 公众号 全网同名「吉豆茄」" -ForegroundColor Yellow
        Write-Host " 源码：https://github.com/jidouqie/goldcage" -ForegroundColor Yellow
    }
    if ($OpenBrowser) { Start-Sleep -Seconds 5 }
}

# 从 Windows 这一侧试一次代理：本机代理用 127.0.0.1，局域网代理用填写的地址
function Test-Proxy([string]$ProxyHost, [int]$Port) {
    $h = $ProxyHost
    if ($h -eq 'host.docker.internal') { $h = '127.0.0.1' }
    $curl = Join-Path $env:SystemRoot 'System32\curl.exe'
    if (Test-Path -LiteralPath $curl) {
        $code = & $curl -s -o NUL -m 8 -w '%{http_code}' --socks5-hostname "${h}:$Port" 'https://www.gstatic.com/generate_204' 2>$null
        return ($code -eq '204')
    }
    $c = New-Object Net.Sockets.TcpClient
    try { return ($c.ConnectAsync($h, $Port).Wait(3000) -and $c.Connected) } catch { return $false } finally { $c.Close() }
}

# 首次使用（例如刚克隆开源仓库）：从 .example 模板生成本机配置，并询问上游代理
$Example = Join-Path $Root '.env.example'
if (-not (Test-Path -LiteralPath $EnvFile) -and (Test-Path -LiteralPath $Example)) {
    Copy-Item -LiteralPath $Example -Destination $EnvFile
    Set-EnvValue 'BOX_SCALE' (Get-RecommendedBoxScale)
}
$SingBox = Join-Path $Root 'proxy/sing-box.json'
$SingBoxExample = Join-Path $Root 'proxy/sing-box.json.example'
if ((-not (Test-Path -LiteralPath $SingBox) -and (Test-Path -LiteralPath $SingBoxExample)) -or ($Auto -and $Proxy)) {
    $proxyHost = ''; $port = 0
    if ($Auto) {
        if ($Proxy) {
            $ans = $Proxy.Trim() -replace '^[A-Za-z0-9]+://', '' -replace '/+$', ''
            if ($ans -match '^([0-9]{1,5})$') { $proxyHost = 'host.docker.internal'; $port = [int]$Matches[1] }
            elseif ($ans -match '^([A-Za-z0-9.\-]+):([0-9]{1,5})$') { $proxyHost = $Matches[1]; $port = [int]$Matches[2] }
            else { Fail "-Proxy 参数格式无效（应为端口如 7890，或 IP:端口如 192.168.1.10:7890）：$Proxy" }
            if ($proxyHost -in 'localhost', '127.0.0.1') { $proxyHost = 'host.docker.internal' }
            if (-not (Test-Proxy $proxyHost $port)) { Fail "指定的代理 ${proxyHost}:$port 无法连通（需同时支持 SOCKS5 与 HTTP 的混合端口）" }
        } else {
            $cands = [System.Collections.Generic.List[int]]::new()
            try {
                $ie = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -ErrorAction SilentlyContinue
                if ($ie -and $ie.ProxyServer) {
                    foreach ($m in [regex]::Matches([string]$ie.ProxyServer, ':([0-9]{2,5})')) {
                        $p = [int]$m.Groups[1].Value
                        if ($p -ge 1 -and $p -le 65535 -and -not $cands.Contains($p)) { $cands.Add($p) }
                    }
                }
            } catch { }
            foreach ($p in @(7890, 7897, 7891, 10808, 10809, 20170, 1080, 3066)) {
                if (-not $cands.Contains($p)) { $cands.Add($p) }
            }
            foreach ($p in $cands) {
                if ((Test-PortLocal $p) -and (Test-Proxy 'host.docker.internal' $p)) {
                    $proxyHost = 'host.docker.internal'; $port = $p; break
                }
            }
            if ($port -le 0) {
                Fail "自动探测未找到可用的本机 SOCKS5 混合代理端口。请确认代理软件已开启，或向用户询问端口后重跑：powershell -NoProfile -ExecutionPolicy Bypass -File .\windows\goldcage.ps1 -Action start -Auto -Proxy <端口或IP:端口>"
            }
        }
    } else {
        Write-Host ""
        Write-Host "【首次配置：上游代理】" -ForegroundColor Cyan
        Write-Host "  容器的全部流量会经 sing-box 透明网关转发到这个代理，它要同时支持 SOCKS5 和 HTTP（混合端口）。"
        Write-Host "  代理软件装在这台电脑上：只填端口，例如 7890"
        Write-Host "  代理在局域网另一台电脑上：填 IP:端口，例如 192.168.1.10:7890（那台电脑的代理要开启「允许局域网连接」）"
        while ($true) {
            $raw = Read-Host "  请输入代理（直接回车默认 7890）"
            if ($null -eq $raw) { Fail "没有读到输入，请双击 windows\start.bat 运行" }
            $ans = $raw.Trim() -replace '^[A-Za-z0-9]+://', '' -replace '/+$', ''
            if ($ans -eq '') { $ans = '7890' }
            if ($ans -match '^([0-9]{1,5})$') { $proxyHost = 'host.docker.internal'; $port = [int]$Matches[1] }
            elseif ($ans -match '^([A-Za-z0-9.\-]+):([0-9]{1,5})$') { $proxyHost = $Matches[1]; $port = [int]$Matches[2] }
            else { Write-Host "  ✗ 格式不对：只填端口（7890），或者填 IP:端口（192.168.1.10:7890）" -ForegroundColor Yellow; continue }
            if ($port -lt 1 -or $port -gt 65535) { Write-Host "  ✗ 端口要在 1 到 65535 之间" -ForegroundColor Yellow; continue }
            # 容器里的 127.0.0.1 是容器自己，本机代理要经 host.docker.internal 访问
            if ($proxyHost -in 'localhost', '127.0.0.1') { $proxyHost = 'host.docker.internal' }
            Write-Host "  正在测试代理..." -NoNewline
            if (Test-Proxy $proxyHost $port) { Write-Host " 可以连通" -ForegroundColor Green; break }
            Write-Host " 连不通" -ForegroundColor Yellow
            $yn = Read-Host "  请确认代理软件开着、端口没填错。直接回车重新填写，输入 y 仍然使用这个地址"
            if ($null -eq $yn) { Fail "没有读到输入，请双击 windows\start.bat 运行" }
            if ($yn -match '^[yY]') { break }
        }
    }
    $srcSb = if (Test-Path -LiteralPath $SingBox) { $SingBox } else { $SingBoxExample }
    $json = [IO.File]::ReadAllText($srcSb)
    $json = [regex]::Replace($json, '("outbounds"[\s\S]*?"server":\s*")[^"]*(")', "`${1}$proxyHost`${2}")
    $json = [regex]::Replace($json, '("outbounds"[\s\S]*?"server_port":\s*)[0-9]+', "`${1}$port")
    [IO.File]::WriteAllText($SingBox, $json, (New-Object Text.UTF8Encoding($false)))
    if (Test-Path -LiteralPath $EnvFile) { Set-EnvValue 'PROXY_URL' "http://${proxyHost}:$port" }
    if ($proxyHost -eq 'host.docker.internal') { $shown = "本机端口 $port" } else { $shown = "${proxyHost}:$port" }
    Write-Host "  ✓ 已配置上游代理：$shown" -ForegroundColor Green
}
if (-not (Test-Path -LiteralPath $EnvFile)) { Fail "找不到 .env 配置文件，也没有 .env.example 模板，请确认项目文件完整" }

if ($Action -in @('claude', 'shell')) {
    Ensure-Docker
    $cid = (Invoke-Compose ps -q desktop 2>$null)
    $running = $false
    if ($cid) {
        $st = (docker inspect -f '{{.State.Running}}' $cid 2>$null)
        if ($st -eq 'true') { $running = $true }
    }
    if (-not $running) {
        Write-Host "GoldCage 当前未运行，正在后台启动（不打开网页桌面）..." -ForegroundColor Cyan
        Start-Box $false
    } else {
        Test-AndLockRegionIp
        Ensure-Hostrun $false *> $null
    }

    function ConvertTo-ContainerCwd([string]$HostPath) {
        if (-not $HostPath) { return $null }
        $norm = ($HostPath -replace '\\', '/').TrimEnd('/')
        if ($norm -match '^/(workspace|skills|config)(/|$)') { return $norm }
        $pairs = @(
            @('/workspace/code',      (Get-EnvValue 'CODE_DIR')),
            @('/workspace/Desktop',   (Get-EnvValue 'DESKTOP_DIR')),
            @('/workspace/Downloads', (Get-EnvValue 'DOWNLOADS_DIR')),
            @('/skills',              (Get-EnvValue 'SKILLS_DIR'))
        )
        foreach ($pair in $pairs) {
            $vm = $pair[0]; $hp = $pair[1]
            if (-not $hp) { continue }
            $hpNorm = ($hp -replace '\\', '/').TrimEnd('/')
            if ($norm.Equals($hpNorm, [StringComparison]::OrdinalIgnoreCase)) { return $vm }
            if ($norm.StartsWith($hpNorm + '/', [StringComparison]::OrdinalIgnoreCase)) {
                return ($vm + '/' + $norm.Substring($hpNorm.Length + 1))
            }
        }
        return $null
    }

    $userCwd = $null
    $forwardArgs = [System.Collections.Generic.List[string]]::new()
    $shellOnly = if ($Action -eq 'shell') { '1' } else { '0' }
    for ($i = 0; $i -lt $PassArgs.Count; $i++) {
        $a = $PassArgs[$i]
        if (($a -eq '-C' -or $a -eq '--cwd') -and ($i + 1) -lt $PassArgs.Count) {
            $userCwd = $PassArgs[$i + 1]; $i++; continue
        }
        if ($a -eq '--shell') { $shellOnly = '1'; continue }
        $forwardArgs.Add($a)
    }

    $targetCwd = $null
    if ($userCwd) {
        $mapped = ConvertTo-ContainerCwd $userCwd
        $targetCwd = if ($mapped) { $mapped } else { $userCwd }
    } elseif ($CallerPwd -and
              -not $CallerPwd.Equals($Root, [StringComparison]::OrdinalIgnoreCase) -and
              -not $CallerPwd.Equals($env:USERPROFILE, [StringComparison]::OrdinalIgnoreCase) -and
              -not $CallerPwd.Equals($PSScriptRoot, [StringComparison]::OrdinalIgnoreCase)) {
        $targetCwd = ConvertTo-ContainerCwd $CallerPwd
    }
    if (-not $targetCwd) {
        $targetCwd = if (Get-EnvValue 'CODE_DIR') { '/workspace/code' } else { '/config' }
    }

    $innerCmd = @(
        'for v in $(compgen -e); do',
        '  case "$v" in',
        '    SELKIES_*|BOX_*|HOST_*|TITLE|LICENSE_KEY|LSIO_*|S6_*|VIRTUAL_ENV|PUID|PGID|START_DOCKER|DISABLE_DRI3|NVIDIA_*|FAKE_UDEV_LIB) unset "$v" ;;',
        '  esac',
        'done',
        'export HOME=/config USER=abc LOGNAME=abc',
        'LANG="en_US.UTF-8"; LC_ALL="en_US.UTF-8"; LANGUAGE="en_US:en"',
        '[ -r /etc/default/locale ] && . /etc/default/locale',
        'TZ="$(cat /etc/timezone 2>/dev/null || true)"',
        'export LANG="${LANG:-en_US.UTF-8}" LC_ALL="${LC_ALL:-$LANG}" LANGUAGE="${LANGUAGE:-en_US:en}" TZ="${TZ:-America/Los_Angeles}"',
        'clean=""',
        'IFS=: read -r -a parts <<<"${PATH:-/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin}"',
        'for p in "${parts[@]}"; do',
        '  case "$p" in /lsiopy/bin|/command|/config/.local/bin|"") continue ;; esac',
        '  clean="${clean:+$clean:}$p"',
        'done',
        'export PATH="/config/.local/bin${clean:+:$clean}"',
        'target_cwd="$1"; shell_only="$2"; shift 2',
        'if [ -d "$target_cwd" ]; then cd "$target_cwd" || cd /config; else cd /config; fi',
        'if [ "$shell_only" = "1" ]; then exec /bin/bash -il "$@"; fi',
        'if [ ! -x /config/.local/bin/claude ]; then',
        '  echo "[GoldCage] 首次运行正在安装官方 Claude Code..." >&2',
        '  curl -fsSL https://claude.ai/install.sh | bash || exit 1',
        'fi',
        'exec /config/.local/bin/claude "$@"'
    ) -join "`n"

    $termVal = if ($env:TERM) { $env:TERM } else { 'xterm-256color' }
    $execArgs = @('exec', '-u', 'abc', '-e', "TERM=$termVal", 'desktop', '/bin/bash', '-c', $innerCmd, 'box-claude', $targetCwd, $shellOnly) + @($forwardArgs)
    Invoke-Compose @execArgs
    exit $LASTEXITCODE
}

if ($Action -eq 'hostrun') {
    Ensure-Docker
    if ((Get-EnvValue 'HOSTRUN_ENABLED') -eq '0' -or -not ((Get-EnvValue 'SKILLS_DIR') -or (Get-EnvValue 'CODE_DIR'))) {
        Setup-HostrunDirs $true
        if ((Get-EnvValue 'HOSTRUN_ENABLED') -eq '0') {
            Write-Host "当前为纯隔离模式，未开启宿主机互通。" -ForegroundColor Yellow
            Read-Host "按回车关闭" | Out-Null
            exit 0
        }
        Write-Host "正在重新挂载共享目录并启动容器..."
        Ensure-Identity
        Invoke-Compose up -d
        if ($LASTEXITCODE -ne 0) { Fail "容器启动失败" }
    } elseif (-not (Invoke-Compose ps -q desktop 2>$null)) {
        Start-Box $false
    }
    Ensure-Hostrun $true
    if (-not $Auto) { Read-Host "按回车关闭" | Out-Null }
    exit 0
}

# 容器常驻后台：已经在运行也先校验出口 IP 是否变动或落入不支持地区，通过后再打开窗口
if ($Action -eq 'start') {
    $port = Get-EnvValue 'DESKTOP_PORT'; if (-not $port) { $port = '3000' }
    $url = "http://127.0.0.1:$port"
    $up = $false
    try { Invoke-WebRequest -UseBasicParsing -TimeoutSec 2 $url | Out-Null; $up = $true } catch { }
    if ($up) {
        Test-AndLockRegionIp
        Write-Host "GoldCage 已在运行：$url" -ForegroundColor Green
        Ensure-Hostrun $false
        if (-not $Auto) {
            Open-Desktop $url
            Update-DesktopShortcut $url
        }
        exit 0
    }
}
if ($Action -eq 'rebuild') {
    Ensure-Docker
    Ensure-Identity
    if ((Get-EnvValue 'BOX_SCALE') -eq '1' -and (Get-RecommendedBoxScale) -eq '2') {
        Write-Host "  💡 检测到当前 Windows 屏幕开启了高分屏/分数缩放（125%+），若觉得桌面字体发糊，可将 .env 中 BOX_SCALE=1 改为 BOX_SCALE=2 后重启容器。" -ForegroundColor Cyan
    }
    Test-AndLockRegionIp
    Write-Host "正在更新镜像：下载最新的基础镜像并重新构建，通常需要几分钟，请不要关闭这个窗口。" -ForegroundColor Yellow
    Invoke-Compose pull --ignore-buildable
    Invoke-Compose build --pull
    if ($LASTEXITCODE -ne 0) { Fail "镜像构建失败，原来的容器没有动。请根据上面的报错排查，或附上这段输出到项目 Issue 反馈" }
    Write-Host "镜像已更新，正在用新镜像重启（登录状态在数据卷里，不会丢）..." -ForegroundColor Green
}
if ($Action -eq 'config') {
    Setup-Dirs $true
    Write-Host ""
    Write-Host "提示：如果改动了「用户数据目录（DATA_DIR）」，之前的登录状态不会自动搬过去；仅修改共享目录不影响登录状态。"
    $yn = Read-Host "现在重启 GoldCage 让新配置生效？(Y/n)"
    if ($yn -match '^[nN]') { exit 0 }
    Invoke-Compose down *> $null
}
Start-Box (-not $Auto)
if ($Auto) {
    $port = Get-EnvValue 'DESKTOP_PORT'; if (-not $port) { $port = '3000' }
    Write-Host "GoldCage 自动部署完成：http://127.0.0.1:$port" -ForegroundColor Green
}
