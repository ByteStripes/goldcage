# Shared by Windows PowerShell 5.1 (startup) and PowerShell 7.4+ (upgrade).
# Never use a project stamp for a different image, or a base image's OCI label.
function Read-GcVersion([string]$Directory, [string]$ImageId) {
    $file = Join-Path $Directory '.goldcage-version.json'
    if (-not (Test-Path -LiteralPath $file)) { return '' }
    $item = Get-Item -LiteralPath $file -Force -ErrorAction Stop
    if ($item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $item.Length -gt 2048) {
        throw '项目版本记录不是常规文件。'
    }
    try { $state = [IO.File]::ReadAllText($file) | ConvertFrom-Json -ErrorAction Stop }
    catch { throw '项目版本记录无法读取。' }
    if ($state.repo -cne 'ByteStripes/goldcage' -or $state.revision -cnotmatch '^[a-f0-9]{40}$' -or
        $state.image -cnotmatch '^sha256:[a-f0-9]{64}$') { throw '项目版本记录格式无效。' }
    if ($state.image -ceq $ImageId) { return [string]$state.revision }
    return ''
}

function Save-GcVersion([string]$Directory,[string]$ImageId,[string]$Revision) {
    if ($Revision -cnotmatch '^[a-f0-9]{40}$' -or $ImageId -cnotmatch '^sha256:[a-f0-9]{64}$') {
        throw '无法记录项目版本。'
    }
    $file = Join-Path $Directory '.goldcage-version.json'
    $temp = "$file.$([guid]::NewGuid().ToString('N')).tmp"
    $data = @{ repo='ByteStripes/goldcage'; revision=$Revision; image=$ImageId } | ConvertTo-Json -Compress
    try {
        [IO.File]::WriteAllText($temp, $data, [Text.UTF8Encoding]::new($false))
        if (Test-Path -LiteralPath $file) {
            $null = Read-GcVersion $Directory $ImageId
            [IO.File]::Replace($temp,$file,"$temp.old")
        } else { [IO.File]::Move($temp,$file) }
    } finally {
        foreach ($f in $temp,"$temp.old") { if ([IO.File]::Exists($f)) { try { [IO.File]::Delete($f) } catch {} } }
    }
}

function Read-GcPublicApi([string]$Path) {
    # Fixed public repository. Neither proxy credentials nor the local project path are sent.
    $url = "https://api.github.com/repos/ByteStripes/goldcage/$Path"
    $req = [Net.HttpWebRequest]::Create($url)
    $req.UserAgent = 'GoldCage-Windows/1.0'
    $req.Accept = 'application/vnd.github+json'
    $req.AllowAutoRedirect = $false
    $req.Timeout = 5500
    $req.ReadWriteTimeout = 5500
    $req.Headers['Cache-Control'] = 'no-cache'
    $response = $reader = $null
    try {
        $response = $req.GetResponse()
        if ([int]$response.StatusCode -ne 200) { throw 'GitHub 响应异常。' }
        $reader = [IO.StreamReader]::new($response.GetResponseStream(),[Text.Encoding]::UTF8)
        return ConvertFrom-Json -InputObject ($reader.ReadToEnd()) -ErrorAction Stop
    } finally {
        if ($reader) { $reader.Dispose() }
        if ($response) { $response.Dispose() }
    }
}

function Get-GcMainRevision {
    $ref = Read-GcPublicApi 'git/ref/heads/main'
    if ($ref.ref -cne 'refs/heads/main' -or $ref.object.type -cne 'commit' -or
        $ref.object.sha -cnotmatch '^[a-f0-9]{40}$') { throw 'GitHub 版本信息无效。' }
    return [string]$ref.object.sha
}

function Test-GcNewer([string]$From,[string]$To) {
    if ($From -ceq $To) { return $false }
    $comparison = Read-GcPublicApi "compare/$From...${To}?per_page=1"
    if ($comparison.status -cne 'ahead' -or $comparison.merge_base_commit.sha -cne $From -or
        $comparison.behind_by -ne 0 -or $comparison.ahead_by -lt 1) {
        throw 'main 已分叉或回退，不自动降级。'
    }
    return $true
}

function Get-GcSourceRevision([string]$Directory) {
    # git archive expands the placeholder. A checkout can instead use Git's HEAD.
    $path = Join-Path $Directory '.goldcage-source'
    if (Test-Path -LiteralPath $path -PathType Leaf) {
        $sha = [IO.File]::ReadAllText($path).Trim()
        if ($sha -cmatch '^[a-f0-9]{40}$') { return $sha }
    }
    if ((Test-Path -LiteralPath (Join-Path $Directory '.git')) -and (Get-Command git -CommandType Application -ErrorAction SilentlyContinue)) {
        $sha = & git -C $Directory rev-parse --verify HEAD 2>$null
        if ($LASTEXITCODE -eq 0 -and $sha -cmatch '^[a-f0-9]{40}$') { return [string]$sha }
    }
    return ''
}

function Test-GcCurrentFiles([string]$Directory,[string]$Revision) {
    # Fallback for ZIP services which don't expand export-subst. Never assign a
    # version solely because the project had no saved revision.
    $tree = Read-GcPublicApi "git/trees/${Revision}?recursive=1"
    if ($tree.truncated -ne $false -or $tree.sha -cne $Revision) { throw 'GitHub 文件清单不完整。' }
    $seen = @{}
    foreach ($entry in $tree.tree) {
        $name = [string]$entry.path
        if ($entry.type -ne 'blob' -or $name -cnotmatch '^(desktop/|launcher/(server\.ps1|ui/index\.html)$|proxy/(render-singbox\.ps1|net-entrypoint\.sh|sing-box\.json\.example)$|\.env\.example$|compose\.custom\.yaml\.example$|LICENSE(-NO-AI-TRAINING)?$|windows/[^/]+\.(bat|cmd|ps1|psm1|psd1)$|Start-GoldCage\.cmd$|Upgrade-Existing\.cmd$|README\.md$)') { continue }
        if ($name -match '(^|/)\.{1,2}(/|$)|[\\:<>?"*|]|[. ](/|$)' -or $seen.ContainsKey($name)) { throw '不支持的源码路径。' }
        $seen[$name] = $true
        $file = Join-Path $Directory $name
        if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { return $false }
        $info = Get-Item -LiteralPath $file -Force -ErrorAction Stop
        if ($info.Length -ne $entry.size -or ($info.Attributes -band [IO.FileAttributes]::ReparsePoint)) { return $false }
        $sha = [Security.Cryptography.SHA1]::Create()
        $stream = [IO.File]::OpenRead($file)
        try {
            $header = [Text.Encoding]::ASCII.GetBytes("blob $($stream.Length)`0")
            $null = $sha.TransformBlock($header,0,$header.Length,$header,0)
            $buffer = New-Object byte[] 65536
            while (($n = $stream.Read($buffer,0,$buffer.Length)) -gt 0) { $null = $sha.TransformBlock($buffer,0,$n,$buffer,0) }
            $null = $sha.TransformFinalBlock($buffer,0,0)
            if ([BitConverter]::ToString($sha.Hash).Replace('-','').ToLowerInvariant() -cne $entry.sha) { return $false }
        } finally { $stream.Dispose(); $sha.Dispose() }
    }
    return ($seen['desktop/Dockerfile'] -and $seen['windows/goldcage.ps1'] -and $seen['windows/Upgrade-GoldCage.ps1'])
}

function Get-GcImageRevision([string]$ImageId) {
    $stamp = Read-GcVersion $Root $ImageId
    if ($stamp) { return $stamp }
    $labels = & docker image inspect --format '{{with .Config.Labels}}{{index . `io.bytestripes.goldcage.revision`}}|{{index . `org.opencontainers.image.revision`}}{{end}}' $ImageId 2>$null
    if ($LASTEXITCODE -ne 0) { throw '无法读取本机镜像。' }
    if ($labels -cmatch '^([a-f0-9]{40})\|\1$') { return $Matches[1] }
    if ($labels -cmatch '^(?:<no value>)?\|(22e8ce72e2437e60276f9ec0a6c0ac7c59e7ebfa)$') { return $Matches[1] }
    return ''
}

function Get-GcUpgradeOffer([string]$ImageId,[string]$BuiltFrom,[bool]$BuiltNow = $false) {
    $ErrorActionPreference = 'Stop'
    if ($BuiltFrom) { Save-GcVersion $Root $ImageId $BuiltFrom }
    $installed = Get-GcImageRevision $ImageId
    Write-Host '检查 ByteStripes/goldcage 的 main 分支…' -ForegroundColor Cyan
    $latest = Get-GcMainRevision
    # Only files used for a build in this invocation can identify an unstamped image.
    # Extracting a new ZIP over an old running desktop must not mark that image current.
    if ($BuiltNow -and -not $installed -and (Test-GcCurrentFiles $Root $latest)) {
        Save-GcVersion $Root $ImageId $latest
        $installed = $latest
    }
    $short = $latest.Substring(0,7)
    if ($installed -ceq $latest) {
        Write-Host "项目已是最新版本  $short" -ForegroundColor Green
        return
    }
    if ($installed) {
        if (-not (Test-GcNewer $installed $latest)) { return }
        Write-Host "发现项目更新  $($installed.Substring(0,7)) → $short" -ForegroundColor Yellow
    } else {
        Write-Host "当前镜像没有可核实的版本。可备份并迁移到 $short。" -ForegroundColor Yellow
    }
    Write-Host "https://github.com/ByteStripes/goldcage/commit/$latest"
    Write-Host '请先保存工作。若需重建，会短暂停止桌面并备份原数据。登录资料、桌面文件和代理沿用原挂载。'
    $choice = Read-Host '输入 Y 并回车升级，直接回车本次跳过 [y/N]'
    if ($choice -notmatch '^\s*(y|yes)\s*$') { Write-Host '已跳过，下次启动再检查。'; return }
    $program = Get-Command pwsh.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($program) {
        & $program.Source -NoLogo -NoProfile -NonInteractive -Command 'if ($PSVersionTable.PSVersion -lt [version]::new(7,4)) { exit 1 }'
        if ($LASTEXITCODE -eq 0) { return @{ Program=$program.Source; Revision=$latest; Image=$ImageId } }
    }
    Write-Warning '升级需要 PowerShell 7.4 或更高版本。本次继续使用原桌面。'
    Write-Host '可从微软安装后重新启动。安装命令  winget install --id Microsoft.PowerShell --exact'
    Read-Host '按回车打开原桌面' | Out-Null
}
