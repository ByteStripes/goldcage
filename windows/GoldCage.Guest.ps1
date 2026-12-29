#Requires -Version 5.1
# Loaded by goldcage.ps1 only for guest operations. The existing Windows updater
# distributes top-level scripts, so keep the small guest-only recipes here.
function Get-GcGuestOrigins([string]$Address) {
    $local = 'http://127.0.0.1:13001'
    $value = $Address.Trim()
    if (-not $value) { return $local }
    $uri = $null
    if ($value -notmatch '^https://[a-z0-9.-]+(?::[0-9]{1,5})?/?$' -or
        -not [Uri]::TryCreate($value,[UriKind]::Absolute,[ref]$uri) -or $uri.Port -lt 1 -or
        $uri.HostNameType -notin 'Dns','IPv4' -or $uri.Host.EndsWith('.') -or
        $uri.Host -notmatch '^[a-z0-9](?:[a-z0-9-]*[a-z0-9])?(?:\.[a-z0-9](?:[a-z0-9-]*[a-z0-9])?)*$') {
        throw '请输入完整的 HTTPS 来源，只含主机名或 IPv4 和可选端口，不含账号、路径、参数或通配符。'
    }
    return $uri.GetLeftPart([UriPartial]::Authority) + ',' + $local
}

function New-GcGuestSpec([string]$Directory, [string]$ImageId, [string]$Origins) {
    $ErrorActionPreference = 'Stop'
    # The build context contains just the guard Dockerfile and its packet filter.
    $guard = Join-Path $Directory 'guard'
    $seccomp = Join-Path $Directory 'seccomp'
    $null = [IO.Directory]::CreateDirectory($guard)
    $null = [IO.Directory]::CreateDirectory($seccomp)
    [IO.File]::Copy((Join-Path $Root 'desktop/seccomp/chrome-userns.json'), (Join-Path $seccomp 'chrome-userns.json'))
    $utf8 = [Text.UTF8Encoding]::new($false)
    $compose = @'
name: goldcage-guest
services:
  guard:
    container_name: goldcage-guest-net
    image: goldcage-guest-guard:local-v1
    build: ./guard
    restart: "no"
    read_only: true
    labels:
      org.goldcage.guest: "windows-v1"
    cap_drop: [ALL]
    cap_add: [NET_ADMIN]
    security_opt:
      - no-new-privileges=true
    ports:
      - "127.0.0.1:13001:3000/tcp"
  desktop:
    container_name: goldcage-guest-desktop
    image: "__IMAGE__"
    pull_policy: never
    restart: "no"
    labels:
      org.goldcage.guest: "windows-v1"
    network_mode: service:guard
    depends_on: [guard]
    cap_drop: [NET_RAW]
    security_opt:
      - seccomp=./seccomp/chrome-userns.json
      - no-new-privileges=true
    shm_size: 2gb
    mem_limit: 6g
    environment:
      PUID: "1000"
      PGID: "1000"
      TITLE: "Guest Desktop"
      TZ: America/Los_Angeles
      BOX_TZ: America/Los_Angeles
      BOX_COUNTRY: US
      BOX_LANG: en_US.UTF-8
      GDK_SCALE: "1"
      QT_SCALE_FACTOR: "1"
      START_DOCKER: "false"
      HOSTRUN_ENABLED: "0"
      SELKIES_COMMAND_ENABLED: "false"
      SELKIES_ENABLE_CLIPBOARD: "false"
      SELKIES_CLIPBOARD_ENABLED: "false"
      NO_WEBCAM: "true"
      SELKIES_ALLOWED_ORIGINS: "__ORIGINS__"
      SELKIES_ENCODER: "h264enc,jpeg"
      SELKIES_USE_CSS_SCALING: "false"
      HTTP_PROXY: ""
      HTTPS_PROXY: ""
      ALL_PROXY: ""
      FTP_PROXY: ""
      NO_PROXY: ""
      http_proxy: ""
      https_proxy: ""
      all_proxy: ""
      ftp_proxy: ""
      no_proxy: ""
    volumes:
      - type: volume
        source: profile
        target: /config
        volume:
          nocopy: true
volumes:
  profile:
    name: goldcage_guest_profile
    labels:
      org.goldcage.guest: "windows-v1"
'@
    $dockerfile = @'
FROM alpine:3.22
RUN apk add --no-cache nftables
COPY guest.nft /guest.nft
CMD ["sh","-ec","nft -f /guest.nft; exec sleep infinity"]
'@
    $rules = @'
# This table lives only in the guest network namespace.
table inet gc_guest {
    chain output {
        type filter hook output priority filter; policy drop;
        oifname "lo" accept
        ct state established,related accept
        ip daddr { 0.0.0.0/8, 10.0.0.0/8, 100.64.0.0/10, 169.254.0.0/16, 172.16.0.0/12, 192.0.0.0/24, 192.168.0.0/16, 224.0.0.0/4, 240.0.0.0/4 } counter drop
        ip protocol tcp tcp dport { 80, 443 } accept
    }
}
'@
    $compose = $compose.Replace('__IMAGE__', $ImageId).Replace('__ORIGINS__', $Origins)
    [IO.File]::WriteAllText((Join-Path $Directory 'guest-compose.yaml'), $compose.Replace("`r`n","`n") + "`n", $utf8)
    [IO.File]::WriteAllText((Join-Path $Directory 'guest.env'), '', $utf8)
    [IO.File]::WriteAllText((Join-Path $guard 'Dockerfile'), $dockerfile.Replace("`r`n","`n") + "`n", $utf8)
    [IO.File]::WriteAllText((Join-Path $guard 'guest.nft'), $rules.Replace("`r`n","`n") + "`n", $utf8)
}

function Invoke-GcGuestDocker([string[]]$Arguments) {
    $reply = & docker @Arguments
    if ($LASTEXITCODE -ne 0) { throw '访客 Docker 操作失败，请检查上面的提示。' }
    return ($reply -join "`n").Trim()
}

function Get-GcGuestField([string]$Id,[string]$Format) {
    Invoke-GcGuestDocker @('container','inspect','-f',$Format,$Id)
}

function Get-GcGuestId([string]$Name) {
    $id = Invoke-GcGuestDocker @('ps','-aq','--no-trunc','--filter',"name=^/$Name$")
    if ($id -and ($id -cnotmatch '^[0-9a-f]{64}$' -or
        (Get-GcGuestField $id '{{index .Config.Labels `org.goldcage.guest`}}') -cne 'windows-v1' -or
        (Get-GcGuestField $id '{{index .Config.Labels `com.docker.compose.project`}}') -cne 'goldcage-guest')) {
        throw '访客容器名称已被其他项目占用，未接管。'
    }
    return $id
}

function Test-GcGuestVolume([string]$Id) {
    $name = 'goldcage_guest_profile'
    $found = Invoke-GcGuestDocker @('volume','ls','--format','{{.Name}}','--filter',"name=^$name$")
    if (-not $found) { return $false }
    $marker = Invoke-GcGuestDocker @('volume','inspect','-f','{{.Driver}}|{{len .Options}}|{{index .Labels `org.goldcage.guest`}}|{{index .Labels `com.docker.compose.project`}}',$name)
    if ($found -cne $name -or $marker -cne 'local|0|windows-v1|goldcage-guest') {
        throw '同名卷不属于访客项目或不是普通 Docker 数据卷，未使用这个卷。'
    }
    $owners = Invoke-GcGuestDocker @('ps','-aq','--no-trunc','--filter',"volume=$name")
    if ($owners -and $owners -cne $Id) { throw '其他容器已挂载访客卷，已取消启动。' }
    return $true
}

function Assert-GcGuest([string]$Id,[string]$GuardId) {
    $mounts = @((ConvertFrom-Json -InputObject (Get-GcGuestField $Id '{{json .Mounts}}')))
    $ports = ConvertFrom-Json -InputObject (Get-GcGuestField $GuardId '{{json .HostConfig.PortBindings}}')
    $bindings = @($ports.'3000/tcp')
    $settings = @((ConvertFrom-Json -InputObject (Get-GcGuestField $Id '{{json .Config.Env}}')))
    $origins = @($settings -cmatch '^SELKIES_ALLOWED_ORIGINS=')
    if ($origins.Count -ne 1) { throw '访客桌面的来源设置缺失或重复。' }
    $allowed = $origins[0].Substring('SELKIES_ALLOWED_ORIGINS='.Length)
    $external = if ($allowed.Contains(',')) { $allowed.Split(',')[0] } else { '' }
    if ($allowed -cne (Get-GcGuestOrigins $external)) { throw '访客来源设置异常。' }
    foreach ($container in $Id,$GuardId) {
        $security = ConvertFrom-Json -InputObject (Get-GcGuestField $container '{{json .HostConfig.SecurityOpt}}')
        if ($security -cnotcontains 'no-new-privileges=true' -or
            (Get-GcGuestField $container '{{.HostConfig.Privileged}}|{{.HostConfig.RestartPolicy.Name}}|{{len .HostConfig.Devices}}') -cne 'false|no|0') {
            throw '访客权限或重启策略已改变，未继续。'
        }
    }
    if ($mounts.Count -ne 1 -or $mounts[0].Type -ne 'volume' -or $mounts[0].Name -cne 'goldcage_guest_profile' -or
        $mounts[0].Destination -cne '/config' -or -not $mounts[0].RW -or
        @($ports.PSObject.Properties).Count -ne 1 -or $bindings.Count -ne 1 -or
        $bindings[0].HostIp -cne '127.0.0.1' -or $bindings[0].HostPort -cne '13001' -or
        (Get-GcGuestField $Id '{{.HostConfig.NetworkMode}}|{{len .HostConfig.CapAdd}}|{{len .HostConfig.PortBindings}}|{{.HostConfig.CapDrop}}').Replace('[CAP_NET_', '[NET_') -cne "container:$GuardId|0|0|[NET_RAW]" -or
        (Get-GcGuestField $GuardId '{{.HostConfig.NetworkMode}}|{{len .Mounts}}|{{.HostConfig.ReadonlyRootfs}}|{{.HostConfig.CapAdd}}|{{.HostConfig.CapDrop}}').Replace('[CAP_NET_', '[NET_') -cne 'goldcage-guest_default|0|true|[NET_ADMIN]|[ALL]' -or
        $settings -cnotcontains 'SELKIES_COMMAND_ENABLED=false' -or $settings -cnotcontains 'HOSTRUN_ENABLED=0' -or
        $settings -cnotcontains 'START_DOCKER=false' -or ($settings -match '^(http|https|all|ftp|no)_proxy=.+')) {
        throw '访客挂载、端口、权限或代理设置不符合预期，未继续。'
    }
    if ($settings -cnotcontains 'SELKIES_ENABLE_CLIPBOARD=false') {
        Write-Warning '旧访客实例可能与本机浏览器同步剪贴板。请在浏览器中拒绝剪贴板权限。'
    }
    if ($external) { Write-Host '访客已配置一个 HTTPS 来源。请确认反向代理已启用身份验证。' }
    else { Write-Host '访客仅配置了本机来源。' }
}

function Get-GcGuestBase {
    # Use the immutable build image only. Never snapshot a user's container.
    $personal = (Get-GcProject).desktop
    if ($personal) { return Get-GcGuestField $personal '{{.Image}}' }

    Write-Host '未安装个人桌面。将从 desktop 目录单独构建访客镜像，不初始化个人数据和 SSH。'
    $argsList = @('build','--progress','plain','--build-arg',"T3_CODE_REFRESH=$([guid]::NewGuid().ToString())")
    if ((Read-Host '构建时借用本机混合代理下载依赖？[y/N]') -match '^(y|yes)$') {
        $proxy = Select-GcProxy
        $url = "http://$($proxy.Server):$($proxy.Port)"
        foreach ($key in 'HTTP_PROXY','HTTPS_PROXY','http_proxy','https_proxy') {
            $argsList += @('--build-arg',"$key=$url")
        }
    }
    $argsList += @('--tag','goldcage-guest-base:local',(Join-Path $Root 'desktop'))
    & docker @argsList | Out-Host
    if ($LASTEXITCODE -ne 0) { throw '访客基础镜像构建失败。请检查上方下载提示。' }
    return Invoke-GcGuestDocker @('image','inspect','-f','{{.Id}}','goldcage-guest-base:local')
}

function New-GcGuest {
    if (Invoke-GcGuestDocker @('ps','-aq','--filter','label=com.docker.compose.project=goldcage-guest')) {
        throw '访客项目已有其他容器，请先在 Docker Desktop 核对。'
    }
    Write-Host '本机使用请直接回车。通过 FRP 访问时，填写带 https:// 的公网 IP 或域名，可带端口。'
    Write-Host '来源限制不能替代认证。请先在 HTTPS 入口启用登录验证，不要输入密码或订阅链接。' -ForegroundColor Yellow
    $origins = Get-GcGuestOrigins (Read-Host '访客 HTTPS 来源（可选）')
    $imageId = Get-GcGuestBase
    if ($imageId -cnotmatch '^sha256:[0-9a-f]{64}$') { throw '无法确认访客基础镜像。' }
    # Prevent Compose from reading the personal .env or compose.override.yaml.
    $dir = Join-Path ([IO.Path]::GetTempPath()) ('GoldCage-Guest-' + [guid]::NewGuid().ToString('N'))
    try {
        New-GcGuestSpec $dir $imageId $origins
        Push-Location -LiteralPath $dir
        try {
            $argsList = @('compose','--project-directory',$dir,'--env-file','guest.env','-f','guest-compose.yaml','-p','goldcage-guest')
            Write-Host '正在构建访客网络防火墙。首次需下载 Alpine 与 nftables。'
            & docker @argsList build guard | Out-Host
            if ($LASTEXITCODE -ne 0) { throw '无法构建网络防火墙。请检查 Docker 镜像及软件源连接。' }
            & docker @argsList create --no-build --pull never desktop | Out-Host
            if ($LASTEXITCODE -ne 0) { throw '创建访客容器失败，请检查 Compose 输出。' }
        } finally { Pop-Location }
    } finally {
        if ([IO.Directory]::Exists($dir)) { [IO.Directory]::Delete($dir,$true) }
    }
    return $imageId
}

function Show-GcGuestUpdates([string]$Id) {
    # Only the personal branch may offer a cutover or write its version stamp.
    try {
        $image = Get-GcGuestField $Id '{{.Image}}'
        $revision = Get-GcImageRevision $image
        if (-not $revision) { $revision = Get-GcSourceRevision $Root }
        $latest = Get-GcMainRevision
        if ($revision -and $revision -cne $latest -and (Test-GcNewer $revision $latest)) {
            Write-Warning "仓库有更新 $($latest.Substring(0,7))。请从个人桌面入口升级项目，访客容器不会自动替换。"
        }
    } catch { Write-Warning '本次未能核实仓库版本，访客桌面可继续使用。' }
}

function Test-GcGuestFilter([string]$GuardId) {
    # Windows PowerShell 5.1 can turn stderr into a terminating error even
    # with redirection. A first probe can race the guard's nft startup.
    $ErrorActionPreference = 'Continue'
    $filter = & docker exec $GuardId nft list chain inet gc_guest output 2>$null
    return ($LASTEXITCODE -eq 0 -and ($filter -match 'policy drop') -and ($filter -match '192\.168\.0\.0/16'))
}

function Start-GcGuestDesktop([switch]$Stop,[switch]$SkipUpdateCheck) {
    $id = Get-GcGuestId 'goldcage-guest-desktop'
    $guard = Get-GcGuestId 'goldcage-guest-net'
    if ($Stop) {
        if (Test-GcRunning $id) { $null = Invoke-GcGuestDocker @('stop','-t','30',$id) }
        if (Test-GcRunning $guard) { $null = Invoke-GcGuestDocker @('stop','-t','5',$guard) }
        Write-Host '访客桌面已停止，访客数据卷保留。' -ForegroundColor Green
        return
    }
    Write-Host '所有访客共用同一个桌面、文件和登录会话。只向可信人员开放。' -ForegroundColor Yellow
    if ([bool]$id -ne [bool]$guard) { throw '访客容器不完整，请在 Docker Desktop 检查 goldcage-guest 项目。' }
    if (-not (Test-GcRunning $guard) -and (Test-PortLocal 13001)) {
        throw '访客端口 13001 已被占用。请检查端口映射，未替换其他服务。'
    }
    $haveVolume = Test-GcGuestVolume $id
    if (-not $id) {
        if ($haveVolume) { Write-Host '将沿用之前的访客数据卷。' }
        $imageId = New-GcGuest
        $id = Get-GcGuestId 'goldcage-guest-desktop'
        $guard = Get-GcGuestId 'goldcage-guest-net'
        if (-not $id -or -not $guard -or (Get-GcGuestField $id '{{.Image}}') -cne $imageId) {
            throw '无法核实新建访客容器或其镜像，未启动。'
        }
        $haveVolume = Test-GcGuestVolume $id
    }
    if (-not $haveVolume) { throw '未找到访客专用卷。' }
    Assert-GcGuest $id $guard
    if (-not (Test-GcRunning $guard)) {
        if (Test-GcRunning $id) { $null = Invoke-GcGuestDocker @('stop','-t','30',$id) }
        $null = Invoke-GcGuestDocker @('start',$guard)
    }
    $ready = $false
    for ($n = 0; $n -lt 12; $n++) {
        if (Test-GcGuestFilter $guard) {
            $ready = $true
            break
        }
        Start-Sleep -Milliseconds 500
    }
    if (-not $ready -or (Get-GcPublishedPort $guard) -ne 13001) {
        if (Test-GcRunning $id) { $null = Invoke-GcGuestDocker @('stop','-t','10',$id) }
        throw '访客防火墙或本机端口未就绪，已阻止访客桌面运行。请检查 goldcage-guest-net 日志。'
    }
    if (-not (Test-GcRunning $id)) { $null = Invoke-GcGuestDocker @('start',$id) }
    # The stock Claude Code launcher expects /workspace/code. No host folder
    # is mounted here, so point it at the guest's persistent Desktop.
    $null = Invoke-GcGuestDocker @('exec','--user','0',$id,'sh','-ec',
        'if [ ! -e /workspace/code ] && [ ! -L /workspace/code ]; then mkdir -p /workspace; ln -s /config/Desktop /workspace/code; fi')
    $url = 'http://127.0.0.1:13001/'
    Write-Host '正在等待访客桌面，首次初始化可能需要数分钟…'
    for ($i=0; $i -lt 120; $i++) {
        if (-not (Test-GcRunning $id) -or -not (Test-GcRunning $guard)) { throw '访客容器提前退出，请检查 Docker Desktop 日志。' }
        if ((Test-GcHttp $url) -and (Get-GcPublishedPort $guard) -eq 13001) {
            Write-Host "访客桌面就绪  $url" -ForegroundColor Green
            try {
                $browser = Get-Browser
                if ($browser) { Open-AppWindow $browser $url 'Guest Desktop' }
                else { Start-Process $url }
            } catch { Write-Warning "自动打开失败，请在浏览器访问 $url" }
            if (-not $SkipUpdateCheck) { Show-GcGuestUpdates $id }
            return
        }
        Start-Sleep -Seconds 2
    }
    throw '访客容器已启动，但桌面尚未就绪。请在 Docker Desktop 中检查访客容器。'
}

function Invoke-GcGuest([switch]$Stop,[switch]$SkipUpdateCheck) {
    $ErrorActionPreference = 'Stop'
    # Share the standalone guest launcher's lock as well as the main launch lock.
    $guestLock = [Threading.Mutex]::new($false,'GoldCageGuest-local-13001')
    $held = $false
    try {
        try { $held = $guestLock.WaitOne(0) } catch [Threading.AbandonedMutexException] { $held = $true }
        if (-not $held) { throw '已有访客桌面操作进行中。' }
        Start-GcGuestDesktop -Stop:$Stop -SkipUpdateCheck:$SkipUpdateCheck
    } finally {
        if ($held) { $guestLock.ReleaseMutex() }
        $guestLock.Dispose()
    }
}
