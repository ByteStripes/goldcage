#Requires -Version 7.4
# Offline regression for the no-archive Windows updater. Do not run the updater.
$ErrorActionPreference = 'Stop'
$path = Join-Path (Split-Path -Parent $PSScriptRoot) 'windows/Upgrade-GoldCage.ps1'
$tokens = $errors = $null
$ast = [Management.Automation.Language.Parser]::ParseFile($path,[ref]$tokens,[ref]$errors)
if ($errors.Count) { throw $errors[0].Message }
if ($ast.Extent.Text -match 'config\.tar\.gz|--volumes-from|/bin/tar\b') {
    throw 'The Windows upgrade must not archive the user profile'
}
foreach ($fn in 'Get-GcBlobId','Assert-GcClientParent','Install-GcClientFiles') {
    $def = @($ast.EndBlock.Statements | Where-Object {
        $_ -is [Management.Automation.Language.FunctionDefinitionAst] -and $_.Name -eq $fn
    })
    if ($def.Count -ne 1) { throw "Missing function $fn" }
    . ([scriptblock]::Create($def[0].Extent.Text))
}

$dir = Join-Path ([IO.Path]::GetTempPath()) ("GoldCage files " + [guid]::NewGuid())
$root = Join-Path $dir 'project'
$tree = Join-Path $dir 'source'
$winFiles = @('windows/changed.ps1','windows/unchanged.ps1','windows/new.ps1')
$protectedFiles = @{}
$manifest = @{}
$previousBytes = @{}
$changedWindows = @{}
$missingWindows = @((Join-Path $root $winFiles[2]))
try {
    foreach ($folder in $root,$tree) { $null = [IO.Directory]::CreateDirectory((Join-Path $folder 'windows')) }
    foreach ($name in $winFiles) {
        $file = Join-Path $tree $name
        [IO.File]::WriteAllText($file,'current')
        $manifest[$name] = @{ sha = Get-GcBlobId $file }
        $dst = Join-Path $root $name
        if ($dst -in $missingWindows) { continue }
        [IO.File]::WriteAllText($dst,'current')
        if ($name -eq $winFiles[0]) { [IO.File]::WriteAllBytes($dst,[byte[]](239,187,191,65,13,10)) }
        $protectedFiles[$dst] = (Get-FileHash -LiteralPath $dst).Hash
    }
    Install-GcClientFiles
    if ($changedWindows.Count -ne 2 -or $previousBytes.Count -ne 1 -or
        ($previousBytes[$winFiles[0]] -join ',') -ne '239,187,191,65,13,10') {
        throw 'Expected only original bytes of the overwritten file in memory'
    }
    foreach ($name in $winFiles) {
        if ((Get-GcBlobId (Join-Path $root $name)) -cne $manifest[$name].sha) { throw "Failed to sync $name" }
    }
    if (@(Get-ChildItem -LiteralPath $dir -Recurse -Force -File).Count -ne 6) { throw 'Unexpected extra files' }
    Write-Host 'PASS upgrade avoids profile archive and keeps previous client bytes in memory'
} finally {
    Remove-Item -LiteralPath $dir -Recurse -Force
}
