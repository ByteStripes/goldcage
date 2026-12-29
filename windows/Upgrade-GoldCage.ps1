#Requires -Version 7.4
[CmdletBinding()]
param(
    [string]$ProjectDir,
    # Retain the existing parameter name for callers that customize the build log location.
    [string]$BackupRoot = (Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'GoldCageUpgrade'),
    [switch]$CheckOnly,
    [ValidatePattern('^[a-f0-9]{40}$')][string]$ExpectedRevision,
    [ValidatePattern('^sha256:[a-f0-9]{64}$')][string]$ExpectedImage
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
$repo = 'ByteStripes/goldcage'
. (Join-Path $PSScriptRoot 'GoldCage.Version.ps1')
# Migration marker from the last non-dynamic release. Never used as a download fallback.
$legacyRelease = '22e8ce72e2437e60276f9ec0a6c0ac7c59e7ebfa'
$desk = 'goldcage-desktop-1'
$net = 'goldcage-net-1'
$seccomp = 'seccomp=./desktop/seccomp/chrome-userns.json'
$utf8 = [Text.UTF8Encoding]::new($false)

function Read-GcDocker([string[]]$Command, [string]$Failure) {
    $output = & docker @Command 2>$null
    if ($LASTEXITCODE -ne 0) { throw $Failure }
    return ($output -join "`n").Trim()
}
function Invoke-GcDocker([string[]]$Command, [string]$Failure) {
    & docker @Command
    if ($LASTEXITCODE -ne 0) { throw $Failure }
}
function Get-GcField([string]$Container, [string]$Template) {
    Read-GcDocker @('inspect','--type','container','--format',$Template,$Container) "无法读取 $Container。请启动 Docker Desktop 和原有 GoldCage。"
}
function Convert-GcJson([string]$Json) {
    try { return (ConvertFrom-Json -InputObject $Json -AsHashtable -ErrorAction Stop) }
    catch { throw '无法解析 Docker 或 Compose 返回的配置。为保护凭据，原始内容没有输出。' }
}
function Convert-GcPath([string]$Value) {
    $path = $Value.Replace('\','/')
    if ($IsWindows -and $path -match '^/(?:run/desktop/mnt/host|host_mnt|mnt)/([A-Za-z])(?:/(.*))?$') {
        $path = $Matches[1] + ':/' + $Matches[2]
    }
    if (-not [IO.Path]::IsPathFullyQualified($path)) { throw '发现无法对应到本机的挂载路径。请在现有部署的 Windows 主机上运行。' }
    $path = [IO.Path]::GetFullPath($path).Replace('\','/').TrimEnd('/')
    if ($IsWindows) { return $path.ToLowerInvariant() }
    return $path
}
function Test-GcUnderPath([string]$Child, [string]$Parent) {
    $c = Convert-GcPath $Child
    $p = Convert-GcPath $Parent
    return ($c -ceq $p -or $c.StartsWith("$p/",[StringComparison]::Ordinal))
}
function Get-GcMounts([string]$Container) {
    Convert-GcJson (Get-GcField $Container '{{json .Mounts}}')
}
function Get-GcMountSignature($Type, $Target, $Source, [bool]$ReadOnly) {
    if ($Type -eq 'bind') { $Source = Convert-GcPath $Source }
    return "$Type|$Target|$Source|$ReadOnly"
}
function Get-GcLiveMountSignatures($Mounts) {
    foreach ($m in $Mounts) {
        $source = if ($m.Type -eq 'volume') { $m.Name } else { $m.Source }
        Get-GcMountSignature $m.Type $m.Destination $source (-not [bool]$m.RW)
    }
}
function Assert-GcSameList($Left, $Right, [string]$Message) {
    $a = @($Left | Sort-Object -CaseSensitive) -join "`n"
    $b = @($Right | Sort-Object -CaseSensitive) -join "`n"
    if ($a -cne $b) { throw $Message }
}
function Get-GcPlan([string[]]$ComposeArgs=$compose,[string]$ExpectedSource=$desktopSource) {
    $json = Read-GcDocker ($ComposeArgs + @('config','--format','json')) 'Compose 配置校验失败。现有容器尚未切换。'
    $plan = Convert-GcJson $json
    if ($plan.name -ne 'goldcage' -or $plan.services.desktop.network_mode -ne 'service:net' -or -not $plan.services.net) {
        throw '当前 Compose 项目没有使用预期的 GoldCage 桌面与共享网关。'
    }
    if ((Convert-GcPath $plan.services.desktop.build.context) -cne (Convert-GcPath $ExpectedSource)) {
        throw '桌面构建目录与现有项目不一致，已停止升级。'
    }
    $mounts = foreach ($m in $plan.services.desktop.volumes) {
        $source = $m.source
        if ($m.type -eq 'volume') { $source = $plan.volumes[$source].name }
        if (-not $source -or $m.type -notin @('bind','volume')) { throw '发现自定义或匿名数据挂载，已停止自动升级。' }
        Get-GcMountSignature $m.type $m.target $source ([bool]$m.read_only)
    }
    Assert-GcSameList $mounts $originalMounts 'Compose 的数据挂载与当前容器不一致。为保护现有资料，已停止升级。'
    if (-not $plan.services.desktop.image) { throw 'Compose 未声明桌面镜像名称。' }
    return $plan.services.desktop
}
function Assert-GcGateway {
    if ((Get-GcField $net '{{.Id}}') -ne $netId -or
        (Get-GcField $net '{{.State.StartedAt}}') -ne $netStart -or
        (Get-GcField $net '{{.State.Running}}') -ne 'true') {
        throw '发现网关已停止或在升级期间发生变化。'
    }
    foreach ($file in $configHashes.Keys) {
        if ((Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash -cne $configHashes[$file]) {
            throw '检测到 .env、代理配置或 DNS 文件在升级期间被其他程序修改。'
        }
    }
}

function Write-GcProgressLine([string]$Line, [IO.StreamWriter]$Writer, [Diagnostics.Stopwatch]$Clock) {
    # Both sinks receive the same redacted text. Keep the log local.
    $text = $Line -replace '\x1b\[[0-9;?]*[A-Za-z]', ''
    foreach ($secret in $hiddenBuildValues) { $text = $text.Replace($secret,'[代理地址已隐藏]') }
    $text = $text -replace '(?i)([a-z][a-z0-9+.-]*://)[^/\s@]+@', '$1***@'
    $text = $text -replace '(?i)(https?://[^\s?]+)\?[^\s]+', '$1?[已隐藏]'
    $text = $text -replace '(?i)((?:proxy-)?authorization\s*[:=]\s*|(?:pass(?:word)?|token|secret|api[_-]?key|(?:https?|all)_proxy)\s*=\s*).*', '$1***'
    $lineOut = '[{0:00}:{1:00}:{2:00}] {3}' -f [math]::Floor($Clock.Elapsed.TotalHours),$Clock.Elapsed.Minutes,$Clock.Elapsed.Seconds,$text
    $Writer.WriteLine($lineOut)
    Write-Host $lineOut
}

function Invoke-GcBuild([string[]]$Arguments, [string]$LogPath) {
    $start = [Diagnostics.ProcessStartInfo]::new()
    $start.FileName = (Get-Command docker -CommandType Application | Select-Object -First 1).Source
    $start.UseShellExecute = $false
    $start.WorkingDirectory = $root
    $start.RedirectStandardOutput = $true
    $start.RedirectStandardError = $true
    $start.StandardOutputEncoding = $utf8
    $start.StandardErrorEncoding = $utf8
    $start.Environment['BUILDKIT_PROGRESS'] = 'plain'
    foreach ($arg in $Arguments) { $start.ArgumentList.Add($arg) }
    $timer = [Diagnostics.Stopwatch]::StartNew()
    $writer = [IO.StreamWriter]::new($LogPath,$false,$utf8)
    $writer.AutoFlush = $true
    $proc = $null
    try {
        $proc = [Diagnostics.Process]::Start($start)
        $streams = @($proc.StandardOutput,$proc.StandardError)
        $pending = @($streams[0].ReadLineAsync(), $streams[1].ReadLineAsync())
        $lastMsg = 0
        # BuildKit writes progress to stderr, including successful steps. Drain both streams.
        while ($pending[0] -or $pending[1] -or -not $proc.HasExited) {
            $wait = [Threading.Tasks.Task[]]@($pending | Where-Object { $null -ne $_ })
            if ($wait.Count) { [void][Threading.Tasks.Task]::WaitAny($wait,1000) }
            else { [void]$proc.WaitForExit(1000) }
            for ($i = 0; $i -lt 2; $i++) {
                if ($null -eq $pending[$i] -or -not $pending[$i].IsCompleted) { continue }
                $line = $pending[$i].GetAwaiter().GetResult()
                if ($null -eq $line) { $pending[$i] = $null; continue }
                $pending[$i] = $streams[$i].ReadLineAsync()
                Write-GcProgressLine $line $writer $timer
                $lastMsg = $timer.Elapsed.TotalSeconds
            }
            if ($timer.Elapsed.TotalSeconds - $lastMsg -ge 15 -and -not $proc.HasExited) {
                Write-GcProgressLine 'Docker 构建进程仍在运行，最近 15 秒没有新输出。' $writer $timer
                $lastMsg = $timer.Elapsed.TotalSeconds
            }
        }
        $proc.WaitForExit()
        $code = $proc.ExitCode
        Write-GcProgressLine "Docker 构建结束，退出码 $code" $writer $timer
        if ($code -ne 0) { throw "镜像构建失败，旧桌面未切换。请查看本机日志 $LogPath" }
    } finally {
        if ($null -ne $proc) {
            if (-not $proc.HasExited) { try { $proc.Kill($true) } catch { } }
            $proc.Dispose()
        }
        $timer.Stop()
        $writer.Dispose()
    }
}

function Read-GcGitHub([string]$Resource) {
    $headers = @{ Accept='application/vnd.github+json'; 'Cache-Control'='no-cache' }
    try {
        $reply = Invoke-WebRequest -Uri "https://api.github.com/repos/$repo/$Resource" -Headers $headers -UserAgent 'GoldCage-Fork-Updater/1.0' -TimeoutSec 30 -MaximumRedirection 0 -SkipHttpErrorCheck
    } catch { throw '无法访问 GitHub API。请检查网络和系统代理，稍后重试。未改动当前部署。' }
    if ([int]$reply.StatusCode -in @(403,429)) { throw 'GitHub 暂时限制访问。请稍后重试，当前桌面保持原样。' }
    if ([int]$reply.StatusCode -ne 200) { throw "GitHub 返回 HTTP $($reply.StatusCode)。未取得指定仓库版本，已停止。" }
    try { return ConvertFrom-Json -AsHashtable -InputObject $reply.Content }
    catch { throw 'GitHub 返回的版本信息无法解析，已停止。' }
}
function Get-GcT3Latest {
    $api = 'https://api.github.com/repos/pingdotgg/t3code/releases/latest'
    try {
        $response = Invoke-WebRequest -Uri $api -Headers @{ Accept='application/vnd.github+json'; 'Cache-Control'='no-cache' } -UserAgent 'GoldCage-Fork-Updater/2.0' -TimeoutSec 35 -MaximumRedirection 0
        $release = ConvertFrom-Json -AsHashtable -InputObject $response.Content
    } catch { throw '无法查询 T3 Code 官方稳定版，请检查网络或 GitHub API 限流。原桌面未切换。' }
    if ($release.draft -isnot [bool] -or $release.draft -or $release.prerelease -isnot [bool] -or $release.prerelease -or
        $release.tag_name -cnotmatch '^v([0-9]+\.[0-9]+\.[0-9]+)$') { throw '无法确认 T3 Code 正式版版本号。' }
    $ver = $Matches[1]
    if ([version]$ver -lt [version]'0.1.18') { throw '此版本无法确认支持数据库迁移 185，已停止升级。' }
    $arch = Read-GcDocker @('exec',$deskId,'dpkg','--print-architecture') '未能读取桌面架构。'
    if ($arch -cnotin @('amd64','arm64')) { throw '当前桌面架构没有受支持的 T3 Code 安装包。' }
    $assetName = "T3-Code-$ver-$arch.deb"
    $assets = @($release.assets | Where-Object { $_.name -ceq $assetName -and $_.state -ceq 'uploaded' })
    if ($assets.Count -ne 1 -or $assets[0].digest -cnotmatch '^sha256:[0-9a-f]{64}$' -or
        $assets[0].browser_download_url -cne "https://github.com/pingdotgg/t3code/releases/download/v$ver/$assetName") {
        throw 'T3 Code 发布包缺失，或官方地址及 SHA-256 不完整。请稍后再试。'
    }
    return $ver
}
function Get-GcLiveT3([string]$Box) {
    $v = & docker exec $Box dpkg-query -W '-f=${Version}' t3code 2>$null
    if ($LASTEXITCODE -ne 0) { return '' }
    if ($v -cnotmatch '^[0-9]+\.[0-9]+\.[0-9]+$') { throw '检测到自定义或预览版 T3 Code，无法安全判断版本顺序，已停止。' }
    return [string]$v
}
function Assert-GcT3Minimum([string]$Running) {
    if ($Running -and [version]$Running -gt [version]$t3Target) { throw '本机已有更高版本的 T3 Code，已阻止回退。' }
}

function Get-GcLatest {
    $ref = Read-GcGitHub 'git/ref/heads/main'
    if ($ref.ref -cne 'refs/heads/main' -or $ref.object.type -cne 'commit' -or $ref.object.sha -cnotmatch '^[0-9a-f]{40}$') {
        throw '无法验证 main 分支指向的提交。'
    }
    return [string]$ref.object.sha
}
function Assert-GcForward([string]$From, [string]$To) {
    if ($From -ceq $To) { return }
    $diff = Read-GcGitHub "compare/$From...${To}?per_page=1"
    if ($diff.status -cne 'ahead' -or $diff.merge_base_commit.sha -cne $From -or $diff.behind_by -ne 0 -or $diff.ahead_by -lt 1) {
        throw '仓库分支已回退、发生分叉或无法核实版本先后。不会自动降级。'
    }
    Write-Host "目标分支新增 $($diff.ahead_by) 个提交。"
}
function Get-GcTree([string]$Sha) {
    $listing = Read-GcGitHub "git/trees/${Sha}?recursive=1"
    if ($listing.sha -cne $Sha -or $listing.truncated -ne $false -or -not $listing.tree) {
        throw 'GitHub 文件清单不完整或提交不一致。'
    }
    $entries = @{}
    foreach ($entry in $listing.tree) {
        $name = [string]$entry.path
        if ($name -notmatch '^(desktop|windows|launcher|proxy)(/|$)|^(\.env\.example|compose\.custom\.yaml\.example|LICENSE(-NO-AI-TRAINING)?)$|^compose(\.dmi)?\.yaml$|^proxy$|^(Start-GoldCage\.cmd|Upgrade-Existing\.cmd|README\.md)$') { continue }
        if ($entries.ContainsKey($name) -or $entry.sha -cnotmatch '^[a-f0-9]{40}$' -or
            $name -match '(^|/)\.{1,2}(/|$)|[\x00-\x1f\\:*?"<>|]|[. ](/|$)|^/|//') {
            throw '文件清单中有重复或不兼容的路径，未继续。'
        }
        if ($entry.type -ne 'tree' -and ($entry.type -ne 'blob' -or $entry.mode -notin @('100644','100755'))) {
            throw '当前版本包含不支持的链接或子模块。'
        }
        $entries[$name] = $entry
    }
    foreach ($name in @('desktop','desktop/Dockerfile','desktop/seccomp/chrome-userns.json','desktop/root/usr/local/bin/box-desktop-setup','windows/goldcage.ps1','compose.yaml')) {
        if (-not $entries.ContainsKey($name)) { throw "新版项目结构已经改变，缺少 $name。请先核对迁移说明。" }
    }
    return $entries
}
function Get-GcBlobId([string]$File) {
    # Git's object ID covers the header and the exact bytes, including any BOM / line endings.
    $fileStream = [IO.File]::OpenRead($File)
    $hasher = [Security.Cryptography.IncrementalHash]::CreateHash([Security.Cryptography.HashAlgorithmName]::SHA1)
    try {
        $hasher.AppendData([Text.Encoding]::ASCII.GetBytes("blob $($fileStream.Length)`0"))
        $buffer = [byte[]]::new(65536)
        while (($n = $fileStream.Read($buffer,0,$buffer.Length)) -gt 0) { $hasher.AppendData($buffer,0,$n) }
        return [Convert]::ToHexString($hasher.GetHashAndReset()).ToLowerInvariant()
    } finally { $hasher.Dispose(); $fileStream.Dispose() }
}
function Expand-GcSource([string]$ArchiveFile, [string]$Tree) {
    $zip = [IO.Compression.ZipFile]::OpenRead($ArchiveFile)
    try {
        # Extract only regular files on the allowlist from the locked commit.
        foreach ($name in $manifest.Keys) {
            $entry = $zip.GetEntry("goldcage-$revision/$name")
            if ($null -eq $entry -or $entry.Length -ne $manifest[$name].size) {
                throw "压缩包文件缺失或大小不符  $name"
            }
            $dst = Join-Path $Tree $name
            if (-not (Test-GcUnderPath $dst $Tree)) { throw '组件路径超出临时目录。' }
            [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($dst))
            [IO.Compression.ZipFileExtensions]::ExtractToFile($entry,$dst,$false)
        }
    } finally { $zip.Dispose() }
}
function Assert-GcSource([string]$Tree) {
    $files = @(Get-ChildItem -File -Recurse -Force -LiteralPath $Tree)
    if ($files.Count -ne $manifest.Count) { throw '本地源码文件数与 GitHub 清单不同。' }
    foreach ($file in $files) {
        $name = [IO.Path]::GetRelativePath($Tree,$file.FullName).Replace('\','/')
        if (-not $manifest.ContainsKey($name) -or $name -cne $manifest[$name].path -or
            ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) -or (Get-GcBlobId $file.FullName) -cne $manifest[$name].sha) {
            throw "源码与目标提交不一致，已停止升级  $name"
        }
    }
}
function Get-GcInstalled {
    $stored = Read-GcVersion $root $oldImage
    if ($stored) { return $stored }
    # Older official base images may carry an unrelated OCI revision. Only the 22e8ce7
    # fixed updater and images built by this tool are known to set our release label.
    $stampLabel = Read-GcDocker @('image','inspect','--format','{{with .Config.Labels}}{{index . `io.bytestripes.goldcage.revision`}}{{end}}',$oldImage) '读取当前镜像版本失败。'
    $ociLabel = Read-GcDocker @('image','inspect','--format','{{with .Config.Labels}}{{index . `org.opencontainers.image.revision`}}{{end}}',$oldImage) '读取镜像标签失败。'
    if ($stampLabel -and $stampLabel -ne '<no value>') {
        if ($stampLabel -cnotmatch '^[0-9a-f]{40}$' -or $stampLabel -cne $ociLabel) { throw '当前镜像的版本标记不一致，已停止。' }
        return $stampLabel
    }
    if ($ociLabel -ceq $legacyRelease) { return $legacyRelease }
    return ''
}
function Get-GcWinHash([string]$File) {
    # Recognize Git checkouts and ZIP installs, regardless of BOM and line endings.
    $body = [IO.File]::ReadAllText($File).Replace("`r`n","`n")
    [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($utf8.GetBytes($body)))
}
function Assert-GcFiles {
    foreach ($file in $protectedFiles.Keys) {
        if (-not (Test-Path -LiteralPath $file -PathType Leaf) -or
            (Get-FileHash -Algorithm SHA256 -LiteralPath $file).Hash -cne $protectedFiles[$file]) {
            throw '项目配置或启动文件在升级过程中发生变化，已停止切换。'
        }
    }
    foreach ($file in $missingWindows) {
        if (Test-Path -LiteralPath $file) { throw '发现其他程序新建了同名启动文件，已停止切换。' }
    }
}
function Assert-GcOriginal {
    Assert-GcGateway
    Assert-GcFiles
    if ((Get-GcField $desk '{{.Id}}') -ne $deskId -or (Get-GcField $desk '{{.Image}}') -ne $oldImage -or
        (Get-GcField $desk '{{.State.StartedAt}}') -ne $desktopStart) {
        throw '升级期间原桌面容器已被其他程序替换或重启。'
    }
    $planNow = Get-GcPlan
    if ($planNow.image -cne $originalPlan.image) { throw '原桌面镜像名已改变。' }
}

$knownWin = @{
    'windows/goldcage.ps1' = @('70A5880496AFDD01900F78532B867B52B15E237FC882AEF74CF9D14325CC4C91',
                               '281F2AF4152D607190977DF24BDD37B5021510968EC380E70D4824F4CA291169',
                               '10E9A4302076EB8EB1A8648CEAA3875BDDA9AD3770946B943A59E7665F9BB9BA')
    'windows/config.bat' = @('DCE64BF81ECA5FDD732F420A3C7B219DC42BB5F55053B1CDA8F94024944F0EFE',
                             '5BC1C63F91A0EB8A8BA159FDBD20B92C7397BAB12C8E5C8B73A21225C0485FF4')
    'windows/hostrun.bat' = @('09F7AF3BC1F566CD813A969A60FE1C6509559107FD90C9A45C1569A9F9FF6CFB')
}
$releaseWin = @{
    'windows/check.bat' = 'A8AC04402E406D124C444E675C971299982EE43BB5AC3400F29014A6CF37AC1F'
    'windows/config.bat' = '5BC1C63F91A0EB8A8BA159FDBD20B92C7397BAB12C8E5C8B73A21225C0485FF4'
    'windows/goldcage.ps1' = '1690843221F01C7F35702ED396C5268AB98D34C96C23C38CCC196B49B50E8B94'
    'windows/hostrun.bat' = '09F7AF3BC1F566CD813A969A60FE1C6509559107FD90C9A45C1569A9F9FF6CFB'
    'windows/rebuild.bat' = 'D6364937FD0B92858A162B2F8C886CB959E0747152FCAC86CBD491A66AE03EBF'
    'windows/start.bat' = '03EA303B65BD4D1ACCCD4FECB3A78EECBC6BE5C375702663595FBF32C4D67CD4'
    'windows/stop.bat' = '8C76E05892CA09E15124E16B00BCA4ED91C3949FA3265E7AC17D93FE6C44D3A4'
    'windows/update.bat' = '0C95D9E7C63DDD4458E8A7877B15453593F237EAFE67EAA3FFED99448796D2D1'
}
# The previous ZIP launcher had no image release label.
$knownWin['windows/goldcage.ps1'] = @($knownWin['windows/goldcage.ps1']) + @('36EDA6C8CE0166F648F1494110B96D3D9F6F09379167C128ED895E6833F040BE')
$knownWin['windows/start.bat'] = @($knownWin['windows/start.bat']) + @('3BF6119AEA6CA2BD238E341AC77C086EA0D7518F2622A09D9943364981C624BD')
$knownWin['Start-GoldCage.cmd'] = @($knownWin['Start-GoldCage.cmd']) + @('DCE3E98EBA84CAD9E4346CFBC474E1D06F13A7432D4141C6A68ACAC4C3C29319')
$knownWin['README.md'] = @($knownWin['README.md']) + @('02D37F581B7ECFCD3917D95009943D2E6D8FF4654DE992A8B8609D7BF4C2F2FA','04E9810B9E2947F9BEBB6EE4C71D2C91AEADCB9E0D78E26A8E177EAA7CEC43E1','28ABC5CF9632E85BD40E2E74FEE808B8E20D3F8ACCC5DF1E1ACBE8B797928B97','7F14B20E4C473733C7B897B1B055AFCC341E2EFE914662C8CCAC43F63D8911BE')
# The first integrated updater may have no stamp after a failed version check.
$knownWin['windows/goldcage.ps1'] = @($knownWin['windows/goldcage.ps1']) + @('44F1404FE5FFD8E172850A1ED04D6FB167E775F75B751FEDC8D3861E48A5220E')
$knownWin['windows/Upgrade-GoldCage.ps1'] = @($knownWin['windows/Upgrade-GoldCage.ps1']) + @('51211CD97C815FA426E0E4F5030352AB74CBF17F6FB689BA99002F542AF8A72A')
$knownWin['README.md'] = @($knownWin['README.md']) + @('5DCC6D04DFF4DF06D4B78DA0684A4BE9FBDF5F4C108250D711372BB413933FF2')
# Recognize an unstamped checkout of the first panel release (19b3e3e).
$knownWin['windows/Upgrade-GoldCage.ps1'] = @($knownWin['windows/Upgrade-GoldCage.ps1']) + @('5A82C86F4445EF31160564A2B8530C7E5517A8ED7858972B184085488D3B6C49')
$knownWin['windows/GoldCage.Version.ps1'] = @($knownWin['windows/GoldCage.Version.ps1']) + @('68FD272C109B0F76F3EBE64C40081FEAC5B29F25C3345D6041B220B528D657E6')
$knownWin['windows/goldcage.ps1'] = @($knownWin['windows/goldcage.ps1']) + @('E1EABA96AB935FC35E73403083FDF5C0716A05FA4FFDD1E035015986DCEE9692')
$knownWin['README.md'] = @($knownWin['README.md']) + @('BF616EBDF3E629161A44846A7BC071ADC65E3FC8A960ED615468CD05A36C954D')
# Unstamped installs of the no-archive release (ef11bce).
$knownWin['windows/goldcage.ps1'] = @($knownWin['windows/goldcage.ps1']) + @('2A3F5F41882B6A2424149C1383BEB9F4C43139A45031560C3E13DD78325D294D')
$knownWin['windows/Upgrade-GoldCage.ps1'] = @($knownWin['windows/Upgrade-GoldCage.ps1']) + @('F9CAF4F4BE5E81B0B8F46F724E3DD0036A0DC2E82334A9770B3635143F696EB9')
$knownWin['launcher/server.ps1'] = @($knownWin['launcher/server.ps1']) + @('7D73947B8F601ECDC7737B7E695291949733100F44EAB3BF2955949F179EF771')
$knownWin['README.md'] = @($knownWin['README.md']) + @('FBC66284DD497A34F974C7834592A272803EB25A2FF6B9D5B1CB1C49E25AD50B')
# Known unmodified files from the last release before the panel was added.
$previousClient = @{
    '.env.example' = '0566988ffbdec61577a8e052199fdcceb6600cea'
    'LICENSE' = 'ed199bd49085032be52a4ccee55b1ef31ebedf5f'
    'README.md' = 'a5737f68f6d1d6f8743d6a15e0b94c28a7d5c1ec'
    'proxy/sing-box.json.example' = '8226c1cb48f4877ab28e1c8d5bb6822bf15a9bb5'
    'windows/GoldCage.Guest.ps1' = 'e74473d180fdfeb985910545f50461b88ead66e1'
    'windows/GoldCage.Version.ps1' = '80f8621dc4417e37388ac31d834fa7d72d4342a3'
    'windows/Upgrade-GoldCage.ps1' = 'd0ec966077b6448efbd514af038c5c06c4c2c78f'
    'windows/check.bat' = 'b8d293b2db4ad586eeddcd8b01a7b48b53d117e9'
    'windows/config.bat' = 'b08774675e2f9dd1e180a0df28ffb4d41d9a93d8'
    'windows/goldcage.ps1' = 'a9d01636f8f3d23352eb6d916c838633d3affef5'
    'windows/guest.bat' = 'f8958c24a9de3d3fcb33476de16efbb8fc569575'
    'windows/hostrun.bat' = 'b0906506eeb2a3bb7ce8f45b1ff568107d04a602'
    'windows/rebuild.bat' = '468b3b160dfb400ae88f97f5b7bbfd24ab348e9a'
    'windows/start.bat' = '829391e976ae45361cfe988fd05c5c98be399c00'
    'windows/stop-guest.bat' = '5e3b59fcb8141bbd47220d196fa7e10b1da0e8ca'
    'windows/stop.bat' = 'd358699f1c40f7e5c2687f31700dd295f86948e1'
    'windows/update.bat' = '860a7c4c254cfa9a5b9fdf0cc9265979e42f5d35'
}
function Assert-GcClientParent([string]$Name) {
    $parts = $Name.Split('/')
    $dir = $root
    for ($j = 0; $j -lt $parts.Length - 1; $j++) {
        $dir = Join-Path $dir $parts[$j]
        $item = Get-Item -LiteralPath $dir -Force -ErrorAction SilentlyContinue
        if ($item -and (-not $item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint))) {
            throw "客户端目录不是普通目录，已停止同步  $Name"
        }
    }
}
function Get-GcWinStatus([string]$Name,[switch]$UseManifest) {
    Assert-GcClientParent $Name
    $folder = Join-Path $root 'windows'
    $dirItem = Get-Item -LiteralPath $folder -Force -ErrorAction SilentlyContinue
    if (-not $dirItem) { return 'no-folder' }
    if ($dirItem.Attributes -band [IO.FileAttributes]::ReparsePoint) { return 'folder-link' }
    if (-not $dirItem.PSIsContainer) { return 'no-folder' }
    $path = Join-Path $root $Name
    $item = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
    if (-not $item) { return 'missing' }
    if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { return 'link' }
    if ($item.PSIsContainer) { return 'folder' }
    if ($item.Length -gt 4MB) { return 'unknown' }
    try {
        if ($UseManifest -and (Get-GcBlobId $path) -cin @($baseTree[$Name].sha,$targetTree[$Name].sha)) { return 'verified' }
        if ($previousClient.ContainsKey($Name) -and (Get-GcBlobId $path) -ceq $previousClient[$Name]) { return 'older' }
        $hash = Get-GcWinHash $path
        if ($hash -eq $releaseWin[$Name]) { return 'match' }
        if ($hash -in $knownWin[$Name]) { return 'older' }
    } catch { return 'unreadable' }
    return 'unknown'
}
$winStatusText = @{
    'missing'='未找到此文件或无权访问'
    'no-folder'='未找到常规 windows 目录或无权访问'
    'folder-link'='windows 目录是链接或重解析点'
    'link'='文件是链接或重解析点'
    'folder'='此路径是目录'
    'unreadable'='无法读取文件'
    'unknown'='内容与已知版本不符，可能是其他版本或本地修改'
    'verified'='匹配已核对的仓库版本'
    'match'='内容与 c9fac37 一致'
    'older'='匹配已知旧版'
}

function Install-GcClientFiles {
    foreach ($name in $winFiles) {
        Assert-GcClientParent $name
        $src = Join-Path $tree $name
        $dst = Join-Path $root $name
        $expected = (Get-FileHash -LiteralPath $src -Algorithm SHA256).Hash
        if ($dst -notin $missingWindows) {
            if ((Get-FileHash -LiteralPath $dst -Algorithm SHA256).Hash -cne $protectedFiles[$dst]) {
                throw '启动文件被其他程序改动，已停止同步。'
            }
            if ($expected -ceq $protectedFiles[$dst]) { continue }
            # Only files about to be replaced need rollback bytes. Never copy user data.
            $before = [IO.File]::ReadAllBytes($dst)
            if ([Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($before)) -cne $protectedFiles[$dst]) {
                throw '启动文件读取期间发生改动，已停止同步。'
            }
            $previousBytes[$name] = $before
        }
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($dst))
        Assert-GcClientParent $name
        # Write a complete file beside the destination before the atomic rename.
        $temp = "$dst.$([guid]::NewGuid().ToString('N')).tmp"
        try {
            [IO.File]::Copy($src,$temp,$false)
            if ((Get-GcBlobId $temp) -cne $manifest[$name].sha) { throw "启动文件校验失败  $name" }
            if ($dst -in $missingWindows) { [IO.File]::Move($temp,$dst) }
            else { [IO.File]::Move($temp,$dst,$true) }
            $changedWindows[$name] = $expected
        } finally { if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) } }
        if ((Get-FileHash -LiteralPath $dst -Algorithm SHA256).Hash -cne $expected) {
            throw 'Windows 启动文件复制校验失败。'
        }
    }
}

$lock = [Threading.Mutex]::new($false,'GoldCageUpgrade-default-local')
$locked = $false
try {
try { $locked = $lock.WaitOne(0) } catch [Threading.AbandonedMutexException] { $locked = $true }
if (-not $locked) { throw '另一份升级程序仍在运行，请等它完成。' }
$context = Read-GcDocker @('context','show') 'Docker Desktop 尚不可用。'
$endpoint = if ($env:DOCKER_HOST -and -not $env:DOCKER_CONTEXT) { $env:DOCKER_HOST } else {
    Read-GcDocker @('context','inspect','--format','{{.Endpoints.docker.Host}}',$context) '无法读取 Docker context。'
}
if ($endpoint -notmatch '^(npipe|unix)://') { throw '请切换到本机 Docker Desktop 的 Linux 容器引擎。' }
if ((Read-GcDocker @('info','--format','{{.OSType}}') 'Docker Linux 容器引擎尚未启动。') -ne 'linux') { throw '请使用 Linux 容器模式。' }
foreach ($item in @(@{Name=$desk; Service='desktop'},@{Name=$net; Service='net'})) {
    if ((Get-GcField $item.Name '{{index .Config.Labels `com.docker.compose.project`}}') -ne 'goldcage' -or
        (Get-GcField $item.Name '{{index .Config.Labels `com.docker.compose.service`}}') -ne $item.Service -or
        (Get-GcField $item.Name '{{.State.Running}}') -ne 'true') {
        throw '请确认原来的个人网关和桌面都在运行。若两者均已停止，请在 Docker Desktop 中先启动 goldcage-net-1，再启动 goldcage-desktop-1，然后重新运行升级器。'
    }
}
$deskId = Get-GcField $desk '{{.Id}}'
$netId = Get-GcField $net '{{.Id}}'
$netStart = Get-GcField $net '{{.State.StartedAt}}'
$desktopStart = Get-GcField $desk '{{.State.StartedAt}}'
$oldImage = Get-GcField $desk '{{.Image}}'
if ($ExpectedImage -and $ExpectedImage -cne $oldImage) { throw '检测后桌面镜像已变化，请重新启动并检查更新。' }
if ((Get-GcField $desk '{{.HostConfig.NetworkMode}}') -notin @("container:$netId","container:$net")) { throw '桌面未连接当前网关。' }
$port = Get-GcField $net '{{range index .HostConfig.PortBindings `3000/tcp`}}{{println .HostIp ":" .HostPort}}{{end}}'
if ($port -notmatch '^127\.0\.0\.1\s*:\s*(\d{1,5})$') { throw '无法识别当前桌面的本机访问端口。' }
$url = "http://127.0.0.1:$($Matches[1])/"

$labelRoot = Convert-GcPath (Get-GcField $desk '{{index .Config.Labels `com.docker.compose.project.working_dir`}}')
if ($ProjectDir -and (Convert-GcPath (Resolve-Path -LiteralPath $ProjectDir).ProviderPath) -cne $labelRoot) {
    throw '你指定的目录与当前桌面容器的 Compose 项目目录不一致。'
}
$root = (Resolve-Path -LiteralPath $labelRoot).ProviderPath
$desktopSource = Join-Path $root 'desktop'
$baseCompose = Join-Path $root 'compose.yaml'
$configFiles = (Get-GcField $desk '{{index .Config.Labels `com.docker.compose.project.config_files`}}') -split ','
if (-not $configFiles[0] -or (Convert-GcPath $configFiles[0]) -cne (Convert-GcPath $baseCompose)) {
    throw '当前实例使用自定义主 Compose 文件。请先保留该文件，再按其实际配置升级。'
}
$compose = @('compose','--project-directory',$root,'-p','goldcage')
foreach ($file in $configFiles) {
    $path = Convert-GcPath $file
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw '找不到当前实例使用的 Compose 文件。' }
    $compose += @('-f',$path)
}
$envLabel = Get-GcField $desk '{{index .Config.Labels `com.docker.compose.project.environment_file`}}'
$envFiles = if ($envLabel -and $envLabel -ne '<no value>') { $envLabel -split ',' } else { Join-Path $root '.env' }
$configPaths = @{}
$envIndex = 0
foreach ($file in $envFiles) {
    $path = Convert-GcPath $file
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw '找不到当前实例的 .env 文件。' }
    $compose += @('--env-file',$path)
    $envIndex++
    $configPaths["env-$envIndex"] = $path
}
$deskMounts = @(Get-GcMounts $desk)
$netMounts = @(Get-GcMounts $net)
$originalMounts = @(Get-GcLiveMountSignatures $deskMounts)
$profileMount = @($deskMounts | Where-Object Destination -eq '/config')
if ($profileMount.Count -ne 1 -or $profileMount[0].Type -notin @('bind','volume') -or -not $profileMount[0].RW) { throw '无法确认原有 /config 数据挂载。' }
foreach ($entry in @(
    @{Mounts=$netMounts; Destination='/etc/sing-box/config.json'; Name='sing-box.json'},
    @{Mounts=$netMounts; Destination='/etc/resolv.conf'; Name='net-resolv.conf'},
    @{Mounts=$deskMounts; Destination='/etc/resolv.conf'; Name='desktop-resolv.conf'}
)) {
    $m = @($entry.Mounts | Where-Object Destination -eq $entry.Destination)
    if ($m.Count -ne 1 -or $m[0].Type -ne 'bind') { throw '无法确认当前代理或 DNS 文件挂载。' }
    $file = Convert-GcPath $m[0].Source
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { throw '找不到正在使用的代理或 DNS 文件。' }
    $configPaths[$entry.Name] = $file
}
$configHashes = @{}
foreach ($file in $configPaths.Values) { $configHashes[$file] = (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash }
$originalPlan = Get-GcPlan
if ($originalPlan.image -cne (Get-GcField $desk '{{.Config.Image}}')) { throw 'Compose 的镜像名称与当前桌面容器不一致。' }
$oldComposeBytes = [IO.File]::ReadAllBytes($baseCompose)
$oldComposeText = [IO.File]::ReadAllText($baseCompose)
$existingOption = @($originalPlan.security_opt | Where-Object { $_ -match '^seccomp[=:]' })
if ($existingOption.Count -gt 1 -or ($existingOption.Count -eq 1 -and $existingOption[0] -ne $seccomp)) {
    throw '当前桌面有自定义 seccomp 设置。请先核对它与新版 Chrome 沙箱配置的兼容性。'
}
$patchedCompose = $null
if ($existingOption.Count -eq 0) {
    $service = [regex]::Matches($oldComposeText,'(?m)^  desktop:[ \t]*(?:#[^\r\n]*)?(\r?\n)')
    if ($service.Count -ne 1) { throw '无法安全定位 Compose 中的 desktop 服务。' }
    $line = $service[0]
    $newline = $line.Groups[1].Value
    $start = $line.Index + $line.Length
    $tail = $oldComposeText.Substring($start)
    $end = [regex]::Match($tail,'(?m)^(?:[A-Za-z0-9_.-]+:|  [A-Za-z0-9_.-]+:)')
    $section = if ($end.Success) { $tail.Substring(0,$end.Index) } else { $tail }
    if ($section -match '(?m)^    security_opt:') { throw 'desktop 已有其他 security_opt 条目。已保留当前配置。' }
    $patchedCompose = $oldComposeText.Insert($start,"    security_opt:$newline      - $seccomp$newline")
}

Write-Host "当前项目  $root"
Write-Host "桌面入口  $url"
if ($profileMount[0].Type -eq 'volume') { Write-Host "/config 数据卷  $($profileMount[0].Name)" }
else { Write-Host "/config 宿主机目录  $(Convert-GcPath $profileMount[0].Source)" }
Write-Host "检查仓库  $repo  ·  main"
$installed = Get-GcInstalled
$revision = Get-GcLatest
if ($ExpectedRevision -and $revision -cne $ExpectedRevision) {
    throw '确认后 main 已更新，未安装其他提交。请重新启动检查。'
}
$short = $revision.Substring(0,7)
if ($installed) { Write-Host "当前项目版本  $($installed.Substring(0,7))" }
else { Write-Host '原镜像没有版本记录，本次升级会写入版本标记。' }
$sameRevision = $installed -ceq $revision
$baseRev = if ($installed) { $installed } else { $legacyRelease }
Assert-GcForward $baseRev $revision
$targetTree = Get-GcTree $revision
$baseTree = if ($sameRevision) { $targetTree } else { Get-GcTree $baseRev }
foreach ($required in 'windows/GoldCage.Version.ps1','windows/Upgrade-GoldCage.ps1','windows/start.bat','Start-GoldCage.cmd') {
    if (-not $targetTree.ContainsKey($required)) { throw '目标版本不含完整的集成升级器。请核对迁移说明。' }
}
if ($baseTree['compose.yaml'].sha -cne $targetTree['compose.yaml'].sha -or
    $baseTree['compose.dmi.yaml'].sha -cne $targetTree['compose.dmi.yaml'].sha -or
    $baseTree['proxy'].sha -cne $targetTree['proxy'].sha) {
    Write-Warning '仓库的网络或编排模板有变化。工具保留正在使用的本地配置，不自动迁移网关或代理。'
}
$manifest = @{}
foreach ($name in $targetTree.Keys) {
    if ($targetTree[$name].type -eq 'blob' -and $name -cmatch '^(desktop/|launcher/(server\.ps1|ui/index\.html)$|proxy/(render-singbox\.ps1|net-entrypoint\.sh|sing-box\.json\.example)$|\.env\.example$|compose\.custom\.yaml\.example$|LICENSE(-NO-AI-TRAINING)?$|windows/[^/]+\.(bat|cmd|ps1|psm1|psd1)$|Start-GoldCage\.cmd$|Upgrade-Existing\.cmd$|README\.md$)') {
        $manifest[$name] = $targetTree[$name]
    }
}
$winFiles = @($manifest.Keys | Where-Object { $_ -cnotlike 'desktop/*' } | Sort-Object)
$desktopChanged = -not $installed -or $baseTree['desktop'].sha -cne $targetTree['desktop'].sha -or $null -ne $patchedCompose
if (-not (Test-Path -LiteralPath $desktopSource -PathType Container) -or
    ((Get-Item -LiteralPath $desktopSource -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) {
    throw '缺少标准 desktop 源码目录，或该目录是链接。为保护现有资料，已停止。'
}
$stamp = [DateTime]::Now.ToString('yyyyMMdd-HHmmss-fff')
$logRoot = [IO.Path]::GetFullPath($BackupRoot)
$logDirectory = Join-Path $logRoot "goldcage-$stamp"
$parent = Split-Path -Parent $root
if (-not $parent) { $parent = $root }
$stage = Join-Path $parent "goldcage-upgrade-$stamp"
$windowsDir = Join-Path $root 'windows'
$protectedFiles = @{}
foreach ($file in $configFiles) {
    $path = Convert-GcPath $file
    $protectedFiles[$path] = (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash
}
$missingWindows = @()
$approvedFiles = @()
$clientChanged = $false
foreach ($name in $winFiles) {
    $path = Join-Path $root $name
    $status = Get-GcWinStatus $name -UseManifest
    if ($status -eq 'missing' -and $name -ne 'windows/goldcage.ps1') {
        $missingWindows += $path
    } elseif ($status -in 'verified','match','older') {
        $protectedFiles[$path] = (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash
    } elseif ($name -ceq 'README.md' -or $name.EndsWith('.example')) {
        Write-Warning "已保留本地修改过的 $name。"
        continue
    } else {
        throw "已保留 $name，$($winStatusText[$status])。请核对本地启动脚本后重试。"
    }
    if ($status -eq 'missing' -or (Get-GcBlobId $path) -cne $manifest[$name].sha) { $clientChanged = $true }
    $approvedFiles += $name
}
$winFiles = $approvedFiles
# A legacy tool could update the image label but skip all Windows launchers.
if ($sameRevision -and -not $desktopChanged -and -not $clientChanged) {
    Write-Host '已经是最新版本，无需升级。' -ForegroundColor Green
    return
}
foreach ($m in @($deskMounts + $netMounts | Where-Object Type -eq 'bind')) {
    if ((Test-GcUnderPath $m.Source $desktopSource) -or (Test-GcUnderPath $desktopSource $m.Source) -or
        ((Test-GcUnderPath $m.Source $windowsDir) -or (Test-GcUnderPath $windowsDir $m.Source))) {
        throw '项目代码位于共享目录中，已停止升级。请检查桌面、下载或代码目录的共享设置。'
    }
    if ((Test-GcUnderPath $logDirectory $m.Source) -or (Test-GcUnderPath $stage $m.Source)) {
        throw '暂存或日志目录位于当前数据挂载内。请将 -BackupRoot 设在挂载之外，并核对源码位置。'
    }
}
if ((Test-GcUnderPath $logDirectory $desktopSource) -or (Test-GcUnderPath $PSScriptRoot $desktopSource)) {
    throw '请将升级工具和日志保存在 desktop 源码目录以外。'
}
foreach ($file in @($configPaths.Values) + @($protectedFiles.Keys)) {
    if (Test-GcUnderPath $file $desktopSource) { throw 'desktop 源码目录中含有正在使用的配置，已停止。' }
}
if ($IsWindows -and (Test-Path -LiteralPath $logRoot -PathType Container)) {
    # Older upgrade tools have no mutex. Their redirected build.log stays open while building.
    $recent = Get-ChildItem -LiteralPath $logRoot -Directory -Filter 'goldcage-*' | Sort-Object Name -Descending | Select-Object -First 2
    foreach ($dir in $recent) {
        $oldLog = Join-Path $dir.FullName 'build.log'
        if (Test-Path -LiteralPath $oldLog -PathType Leaf) {
            try { [IO.File]::Open($oldLog,'Open','Read','Read').Dispose() }
            catch [IO.IOException] { throw '之前的构建日志仍在写入或被占用。请等旧升级工具完全退出后再运行。' }
        }
    }
}
Write-Host "本次目标  https://github.com/$repo/commit/$revision"
if ($desktopChanged) {
    Write-Host '请先保存工作。升级会短暂停止桌面，沿用原 /config 挂载，不创建数据备份。' -ForegroundColor Yellow
} else {
    Write-Host '桌面组件没有变化，只同步启动器、说明和版本记录。'
}
if (-not $ExpectedRevision -and -not $CheckOnly) {
    $answer = Read-Host "确认升级上面显示的原有项目到 $short 吗？[y/N]"
    if ($answer -notmatch '^(y|yes)$') { Write-Host '已取消升级。'; return }
}
if ($desktopChanged) {
    $t3Target = Get-GcT3Latest
    Assert-GcT3Minimum (Get-GcLiveT3 $deskId)
    $t3InImage = Read-GcDocker @('image','inspect','--format','{{with .Config.Labels}}{{index . `io.bytestripes.goldcage.t3-version`}}{{end}}',$oldImage) '无法读取 T3 Code 版本。'
    if ($t3InImage -and $t3InImage -ne '<no value>') { Assert-GcT3Minimum $t3InImage }
}
if ($CheckOnly) {
    Assert-GcOriginal
    Write-Host '有可用更新，预检通过。未下载源码、构建或重启。请用本版本的升级器继续。'
    return
}
if ($originalPlan.build.dockerfile -notin @('Dockerfile',$null,'') -or $originalPlan.build.dockerfile_inline) {
    throw '检测到自定义 Dockerfile，已保留原构建配置。'
}
$null = New-Item -ItemType Directory -Path $stage
if ($desktopChanged) { $null = New-Item -ItemType Directory -Path $logDirectory }
$previousBytes = @{}
$oldSource = Join-Path $stage 'previous-desktop'
$rollbackTag = "goldcage-desktop:before-$stamp"
$candidateTag = "goldcage-upgrade:desktop-$short-$stamp"
$sourceMoved = $false
$sourceInstalled = $false
$composeChanged = $false
$imageTagged = $false
$desktopStopped = $false
$cutover = $false
$recoveryRequired = $false
$changedWindows = @{}
$buildLog = Join-Path $logDirectory 'build.log'
$hiddenBuildValues = @()
if ($originalPlan.build.args) {
    $hiddenBuildValues += @($originalPlan.build.args.GetEnumerator() | Where-Object {
        $_.Key -match '^(https?|all)_proxy$' -and $_.Value
    } | ForEach-Object { [string]$_.Value })
}
Push-Location -LiteralPath $root
try {
    $unpacked = Join-Path $stage 'source'
    $archive = Join-Path $stage 'source.zip'
    $step = if ($desktopChanged) { '[1/5]' } else { '[1/1]' }
    Write-Host "$step 下载 $short 并按 GitHub 提交清单逐个校验文件…"
    try {
        Invoke-WebRequest -Uri "https://codeload.github.com/$repo/zip/$revision" -OutFile $archive -TimeoutSec 240 -MaximumRedirection 0 -UserAgent 'GoldCage-Fork-Updater/1.0'
    } catch { throw '无法下载已锁定的提交，请检查 GitHub 连接。当前桌面未切换。' }
    $tree = Join-Path $unpacked "goldcage-$revision"
    Expand-GcSource $archive $tree
    $newSource = Join-Path $tree 'desktop'
    Assert-GcSource $tree
    Assert-GcOriginal
    if (-not $desktopChanged) {
        Install-GcClientFiles
        Assert-GcGateway
        if ((Get-GcField $desk '{{.Id}}') -ne $deskId) { throw '操作期间桌面容器发生变化。' }
        Save-GcVersion $root $oldImage $revision
        Write-Host "$short 同步完成，未重建或重启桌面。" -ForegroundColor Green
        return
    }
    # Separate build context and tag. Old desktop, image, project and gateway stay live during the build.
    $override = Join-Path $stage 'candidate.json'
    $spec = @{ services = @{ desktop = @{
        image = $candidateTag
        build = @{ context = $newSource.Replace('\','/').Replace('$','$$'); labels = @{ 'org.opencontainers.image.revision' = $revision; 'io.bytestripes.goldcage.revision' = $revision } }
    } } }
    $spec.services.desktop.build.labels['io.bytestripes.goldcage.t3-version'] = $t3Target
    [IO.File]::WriteAllText($override,($spec | ConvertTo-Json -Depth 10),$utf8)
    $stagedCompose = $compose + @('-f',$override)
    $stagedPlan = Get-GcPlan -ComposeArgs $stagedCompose -ExpectedSource $newSource
    $validFile = $stagedPlan.build.dockerfile -in @('Dockerfile',$null,'')
    if ($stagedPlan.image -cne $candidateTag -or -not $validFile) {
        throw '临时构建计划与标准桌面镜像不符，请检查本机 Compose 覆盖配置。'
    }
    Write-Host '[2/5] 正在构建桌面镜像，原桌面仍可运行。左侧为已用时间。' -ForegroundColor Cyan
    Write-Host "构建日志  $buildLog"
    Write-Host "目标 T3 Code  $t3Target  ·  安装包由构建阶段独立校验"
    Invoke-GcBuild ($stagedCompose + @('--progress','plain','build','--build-arg',"T3_CODE_REFRESH=v$t3Target",'desktop')) $buildLog
    $newImage = Read-GcDocker @('image','inspect','--format','{{.Id}}',$candidateTag) '无法读取新镜像。'
    $builtRevision = Read-GcDocker @('image','inspect','--format','{{index .Config.Labels `org.opencontainers.image.revision`}}',$candidateTag) '无法核对新镜像版本。'
    $builtStamp = Read-GcDocker @('image','inspect','--format','{{index .Config.Labels `io.bytestripes.goldcage.revision`}}',$candidateTag) '无法核对新镜像来源。'
    if ($builtRevision -cne $revision -or $builtStamp -cne $revision) { throw '新镜像版本不符，旧桌面未切换。' }
    Write-Host '[3/5] 离线检查 T3 Code、桌面组件和 hostrun…'
    $builtT3 = Read-GcDocker @('image','inspect','--format','{{index .Config.Labels `io.bytestripes.goldcage.t3-version`}}',$candidateTag) '无法核对镜像的 T3 Code 版本标记。'
    if ($builtT3 -cne $t3Target) { throw '镜像的 T3 Code 版本标记异常，未切换桌面。' }
    $probe = 'test -x /usr/bin/t3code && test -x /usr/local/bin/box-install-t3-code && grep -Fqx "Exec=/usr/bin/t3code --no-sandbox %U" /usr/share/applications/t3code.desktop && test -x /usr/local/bin/box-desktop-setup && test -s /usr/local/share/doc/goldcage/copyright && test -x /usr/local/bin/hostrun && test -s /opt/claude-vm-hostrun/scripts/hostjob.ps1'
    $probe += ' && dpkg-query -W -f="\${Version}" t3code'
    $actualT3 = Read-GcDocker @('run','--rm','--pull','never','--network','none','--read-only','--cap-drop=ALL','--entrypoint','/bin/sh',$newImage,'-ec',$probe) '新镜像未通过离线检查，旧桌面未切换。'
    if ($actualT3 -cne $t3Target) { throw '新镜像内的 T3 Code 版本与本次查询不一致，旧桌面仍在运行。请重新检查更新。' }
    Write-Host "已确认镜像内安装 T3 Code $actualT3，原生入口可用。"
    Assert-GcSource $tree
    Assert-GcOriginal
    Assert-GcT3Minimum (Get-GcLiveT3 $deskId)
    Invoke-GcDocker @('image','tag',$oldImage,$rollbackTag) '无法保留升级前的镜像。'
    Write-Host '[4/5] 正在停止原桌面，直接复用 /config，跳过备份。网关继续运行。'
    $null = Invoke-GcDocker @('stop','--timeout','30',$deskId) '无法停止旧桌面。'
    $desktopStopped = $true
    Write-Host '原桌面已停止，正在核对挂载和代理配置…'
    Assert-GcOriginal
    Move-Item -LiteralPath $desktopSource -Destination $oldSource
    $sourceMoved = $true
    Move-Item -LiteralPath $newSource -Destination $desktopSource
    $sourceInstalled = $true
    if ($null -ne $patchedCompose) {
        $patchedHash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($utf8.GetBytes($patchedCompose)))
        [IO.File]::WriteAllText($baseCompose,$patchedCompose,$utf8)
        $composeChanged = $true
        $protectedFiles[(Convert-GcPath $baseCompose)] = $patchedHash
    }
    Assert-GcOriginal
    $plan = Get-GcPlan
    if (($plan.build.args | ConvertTo-Json -Depth 10 -Compress) -cne ($originalPlan.build.args | ConvertTo-Json -Depth 10 -Compress) -or
        ($plan.environment | ConvertTo-Json -Depth 10 -Compress) -cne ($originalPlan.environment | ConvertTo-Json -Depth 10 -Compress)) {
        throw '项目的原有代理参数或运行环境发生变化，已停止切换。'
    }
    if ($seccomp -notin @($plan.security_opt)) { throw 'Chrome 沙箱配置校验失败。' }
    Invoke-GcDocker @('image','tag',$newImage,$plan.image) '新镜像标记失败。'
    $imageTagged = $true
    $cutover = $true
    Write-Host '[5/5] 使用原始数据挂载重建桌面，核对网关和桌面入口…' -ForegroundColor Cyan
    Invoke-GcDocker ($compose + @('up','-d','--no-deps','--no-build','--pull','never','--force-recreate','desktop')) '新桌面容器创建失败。'
    Assert-GcGateway
    Assert-GcSameList @(Get-GcLiveMountSignatures @(Get-GcMounts $desk)) $originalMounts '新容器的数据挂载与原容器不一致。'
    if ((Get-GcField $desk '{{.Image}}') -ne $newImage -or
        (Get-GcField $desk '{{.HostConfig.NetworkMode}}') -notin @("container:$netId","container:$net")) { throw '新版桌面的镜像或网关连接不符合预期。' }
    $ready = $false
    for ($i=0; $i -lt 60; $i++) {
        try {
            $answer = Invoke-WebRequest -Uri $url -NoProxy -TimeoutSec 3 -MaximumRedirection 0
            if ($answer.StatusCode -eq 200) { $ready = $true; break }
        } catch { }
        if ((Get-GcField $desk '{{.State.Status}}') -in @('exited','dead','restarting')) { throw '新桌面启动后退出。' }
        Start-Sleep -Seconds 2
    }
    if (-not $ready) { throw '新桌面未在等待时限内返回 HTTP 200，将尝试恢复旧桌面。' }
    Assert-GcGateway
    Assert-GcFiles
    if ((Get-GcLiveT3 $desk) -cne $t3Target) { throw '运行中的 T3 Code 与镜像版本不符。' }
    Install-GcClientFiles
    Assert-GcGateway
    Save-GcVersion $root $newImage $revision
    Write-Host "$short 升级完成。已集成 T3 Code $t3Target。打开 $url" -ForegroundColor Green
    Write-Host '已核对原 /config 挂载，未生成数据备份。'
    Write-Host "旧镜像  $rollbackTag"
    Write-Host "旧桌面源码  $oldSource"
    # Retire only the extra tag created for this build. Keep the running image and rollback tag.
    $activeId = & docker image inspect --format '{{.Id}}' $plan.image 2>$null
    if ($LASTEXITCODE -eq 0 -and $activeId -ceq $newImage) {
        & docker image rm --no-prune $candidateTag *> $null
        if ($LASTEXITCODE -ne 0) { Write-Warning "临时镜像标签仍保留  $candidateTag" }
    }
} catch {
    $reason = $_.Exception.Message
    if ($changedWindows.Count -or $sourceMoved -or $sourceInstalled -or $composeChanged -or $imageTagged -or $desktopStopped -or $cutover) {
        Write-Warning '正在尝试恢复升级前的桌面。'
        try {
            foreach ($name in $changedWindows.Keys) {
                $dst = Join-Path $root $name
                if ((Test-Path -LiteralPath $dst -PathType Leaf) -and (Get-FileHash -LiteralPath $dst).Hash -ceq $changedWindows[$name]) {
                    if ($dst -in $missingWindows) { Move-Item -LiteralPath $dst -Destination (Join-Path $stage ('unused-' + [IO.Path]::GetFileName($name))) }
                    else { [IO.File]::WriteAllBytes($dst,$previousBytes[$name]) }
                } else { Write-Warning '启动文件发生外部改动，未覆盖。请核对原项目目录。' }
            }
            if ($composeChanged) {
                if ((Get-FileHash -LiteralPath $baseCompose).Hash -ceq $patchedHash) { [IO.File]::WriteAllBytes($baseCompose,$oldComposeBytes) }
                else { Write-Warning 'Compose 文件发生外部改动，未覆盖。请核对原项目目录。' }
            }
            if ($sourceInstalled) { Move-Item -LiteralPath $desktopSource -Destination (Join-Path $stage 'candidate-desktop') }
            if ($sourceMoved) { Move-Item -LiteralPath $oldSource -Destination $desktopSource }
            if ($imageTagged) { Invoke-GcDocker @('image','tag',$oldImage,$originalPlan.image) '旧镜像标签恢复失败。' }
            if ($desktopStopped -or $cutover) {
                $intact = & docker inspect --type container --format '{{.Id}}' $deskId 2>$null
                if ($LASTEXITCODE -eq 0 -and $intact -eq $deskId) {
                    Invoke-GcDocker @('start',$deskId) '无法重新启动旧容器。'
                } else {
                    $null = Get-GcPlan
                    Assert-GcGateway
                    Invoke-GcDocker ($compose + @('up','-d','--no-deps','--no-build','--pull','never','--force-recreate','desktop')) '无法用旧镜像恢复桌面。'
                }
            }
        } catch {
            $recoveryRequired = $true
            Write-Warning "自动恢复未完成。请保留原数据卷，核对项目目录 $root 和暂存目录 $stage"
            if ($imageTagged) { Write-Warning "旧镜像  $rollbackTag" }
        }
    }
    if (-not $recoveryRequired) { Write-Warning '升级未完成。原数据挂载和本地配置文件均保留。' }
    throw $reason
} finally {
    Pop-Location
}
} finally {
    if ($locked) { $lock.ReleaseMutex() }
    $lock.Dispose()
}
