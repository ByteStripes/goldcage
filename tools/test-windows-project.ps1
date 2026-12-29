#Requires -Version 5.1
# Read-only fixtures for project discovery. No real Docker calls or filesystem changes.
$ErrorActionPreference = 'Stop'
$file = Join-Path (Split-Path -Parent $PSScriptRoot) 'windows/goldcage.ps1'
$tokens = $errors = $null
$ast = [Management.Automation.Language.Parser]::ParseFile($file,[ref]$tokens,[ref]$errors)
if ($errors.Count) { throw $errors[0] }
foreach ($def in $ast.EndBlock.Statements) {
    if ($def.Name -in 'ConvertTo-GcProjectPath','Get-GcProject') {
        . ([scriptblock]::Create($def.Extent.Text))
    }
}
function Fail($message) { throw $message }
function docker {
    if ($args[0] -ne 'ps' -or $args -notcontains '--no-trunc' -or $args -notcontains '-a' -or
        $args -notcontains 'label=com.docker.compose.project=goldcage' -or $args -notcontains '--format') {
        throw 'Unexpected Docker call'
    }
    $script:LASTEXITCODE = $script:dockerExit
    $script:rows
}
function Assert-ProjectBlocked([string[]]$InputRows,[string]$Expected) {
    $script:rows = $InputRows
    try { $null = Get-GcProject } catch {
        if ($_.Exception.Message -notmatch $Expected) { throw }
        return
    }
    throw 'Unexpectedly accepted a conflicting or incomplete project'
}

$Root = 'D:\Docker Projects\GoldCage'
$desktopId = 'a' * 64
$netId = 'b' * 64
$otherId = 'c' * 64
$desk = "$desktopId|goldcage-desktop-1|desktop|False|hash|1|$Root\|$Root\compose.yaml,$Root\compose.override.yaml"
$net = "$netId|goldcage-net-1|net|False|hash|1|/run/desktop/mnt/host/d/Docker Projects/goldcage|$Root\compose.yaml"
$helper = "$otherId|temporary_backup|desktop|||||"
$oneoff = "$otherId|goldcage-desktop-run-123|desktop|True|hash|1|C:\other|"
$script:dockerExit = 0
$script:rows = @()
if ((Get-GcProject).Count -ne 0) { throw 'Expected a fresh installation' }
foreach ($desktopRow in @($desk, $desk.Replace("|$Root\|",'||'))) {
    $script:rows = @($helper,$net,$oneoff,$desktopRow)
    $project = Get-GcProject
    if ($project.Count -ne 2 -or $project.desktop -cne $desktopId -or $project.net -cne $netId) {
        throw 'Failed to recognize the original services'
    }
}
Assert-ProjectBlocked @($desk,$net,$desk) 'desktop'
Assert-ProjectBlocked @($desk.Replace($Root,'C:\Other'),$net) 'C:/Other'
Assert-ProjectBlocked @($net.Replace('d/Docker Projects','e/Other'),$desk) 'goldcage-net-1'
Assert-ProjectBlocked @("$desktopId|goldcage-desktop-1|desktop|||||",$net) 'goldcage-desktop-1'
Assert-ProjectBlocked @("$desktopId|goldcage-desktop-1|net|False|hash|1|$Root|") 'goldcage-desktop-1'
Assert-ProjectBlocked @("$otherId|another|desktop|False|hash|1||") 'another'
Assert-ProjectBlocked @("malformed") 'Docker'
$script:dockerExit = 1
Assert-ProjectBlocked @() 'Docker'
Write-Host 'PASS Windows project labels, stopped services, helpers, path aliases and conflict protection'
