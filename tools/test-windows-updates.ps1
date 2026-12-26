#Requires -Version 5.1
# Offline. No Docker, web requests, real user files or upgrade processes.
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
. (Join-Path $repo 'windows/GoldCage.Version.ps1')

$Root = Join-Path ([IO.Path]::GetTempPath()) ('GoldCage update ' + [guid]::NewGuid().ToString('N'))
$null = [IO.Directory]::CreateDirectory($Root)
$old = 'a'*40
$latestTest = 'b'*40
$id = 'sha256:' + ('c'*64)
$other = 'sha256:' + ('d'*64)
$script:status = 'ahead'
$script:prompts = $script:checks = $script:comparisons = 0
$script:labelText = '|'
function docker {
    if ($args[0] -ne 'image' -or $args[1] -ne 'inspect') { throw 'Unexpected Docker operation' }
    $script:LASTEXITCODE = 0
    return $script:labelText
}
function Read-Host {
    $script:prompts++
    return ''
}
function Read-GcPublicApi([string]$Path) {
    if ($Path -eq 'git/ref/heads/main') {
        $script:checks++
        if ($script:status -eq 'offline') { throw 'offline' }
        return @{ ref='refs/heads/main'; object=@{type='commit';sha=$latestTest} }
    }
    if ($Path -eq "compare/$old...${latestTest}?per_page=1") {
        $script:comparisons++
        return @{status=$script:status;merge_base_commit=@{sha=$old};ahead_by=1;behind_by=0}
    }
    throw "Unexpected request $Path"
}
try {
    $file = Join-Path $Root '.goldcage-version.json'
    $source = Join-Path $Root '.goldcage-source'
    [IO.File]::WriteAllText($source,$latestTest)
    if ((Get-GcSourceRevision $Root) -cne $latestTest) { throw 'ZIP revision not recognized' }
    # An extracted ZIP alone is not evidence about an existing running container.
    if (Get-GcUpgradeOffer $id '' $false) { throw 'Unexpected upgrade for unknown image' }
    if ((Test-Path -LiteralPath $file) -or $script:prompts -ne 1) { throw 'Existing image stamped without a build' }
    if (Get-GcUpgradeOffer $id $latestTest $true) { throw 'Offered the current build again' }
    if ((Read-GcVersion $Root $id) -cne $latestTest -or (Read-GcVersion $Root $other)) { throw 'Stamp not bound to image' }
    if ($script:prompts -ne 1 -or $script:checks -ne 2 -or $script:comparisons) { throw 'Redundant check or prompt' }
    Save-GcVersion $Root $id $old
    foreach ($run in 1,2) {
        if (Get-GcUpgradeOffer $id '') { throw 'Pressing Enter approved an update' }
        if ((Read-GcVersion $Root $id) -cne $old) { throw 'Skip advanced the version marker' }
    }
    if ($script:prompts -ne 3 -or $script:comparisons -ne 2) { throw 'Did not recheck on next launch' }
    foreach ($failure in 'behind','diverged','offline') {
        $script:status = $failure
        $blocked = $false
        try { $null = Get-GcUpgradeOffer $id '' } catch { $blocked = $true }
        if (-not $blocked -or $script:prompts -ne 3 -or (Read-GcVersion $Root $id) -cne $old) {
            throw "Unsafe update decision on $failure"
        }
    }
    $script:labelText = "$old|$old"
    if ((Get-GcImageRevision $other) -cne $old) { throw 'Missing previous updater label' }
    $script:labelText = "|$latestTest"
    if (Get-GcImageRevision $other) { throw 'Trusted an unrelated base image label' }
    [IO.File]::WriteAllText($file,'not-json')
    $blocked = $false
    try { Save-GcVersion $Root $id $latestTest } catch { $blocked = $true }
    if (-not $blocked -or [IO.File]::ReadAllText($file) -cne 'not-json') { throw 'Overwrote an invalid stamp' }
    Write-Host 'PASS startup update checks, skip, recheck, offline, fork history and version markers'
} finally {
    Remove-Item -LiteralPath $Root -Recurse -Force
}
