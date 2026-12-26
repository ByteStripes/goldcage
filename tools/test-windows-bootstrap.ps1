#Requires -Version 5.1
# Run with powershell -NoProfile -File tools/test-windows-bootstrap.ps1.
# Load only the functions under test. Never run the interactive launcher.
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$source = Join-Path $repo 'windows/goldcage.ps1'
$tokens = $errors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($source, [ref]$tokens, [ref]$errors)
if ($errors.Count) { throw $errors[0].Message }
foreach ($name in 'Normalize-GcDns', 'New-GcProxyConfig', 'Get-EnvLines', 'Get-EnvValue', 'Get-GcDesktopPort', 'Get-GcPublishedPort') {
    $defs = @($ast.EndBlock.Statements | Where-Object {
        $_ -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $_.Name -eq $name
    })
    if ($defs.Count -ne 1) { throw "Expected exactly one definition of $name" }
    . ([scriptblock]::Create($defs[0].Extent.Text))
}

function Assert-FileBytes([string]$Path, [byte[]]$Bytes, [string]$Message) {
    if ([Convert]::ToBase64String([IO.File]::ReadAllBytes($Path)) -cne [Convert]::ToBase64String($Bytes)) {
        throw $Message
    }
}

$Root = Join-Path ([IO.Path]::GetTempPath()) ('GoldCage test ' + [guid]::NewGuid().ToString('N'))
$proxy = Join-Path $Root 'proxy'
$null = [IO.Directory]::CreateDirectory($proxy)
try {
    $dns = Join-Path $proxy 'resolv.conf'
    $stock = [IO.File]::ReadAllText((Join-Path $repo 'proxy/resolv.conf')).Replace("`r`n", "`n")
    $utf8 = [Text.UTF8Encoding]::new($false)
    $crlf = $stock.Replace("`n", "`r`n")
    $bom = [string][char]0xfeff
    foreach ($variant in $crlf, ($bom + $crlf), ($bom + $stock), $stock.TrimEnd([char]10)) {
        [IO.File]::WriteAllText($dns, $variant, $utf8)
        Normalize-GcDns $dns
        Assert-FileBytes $dns ($utf8.GetBytes($stock)) 'Stock DNS must use LF without BOM'
        Normalize-GcDns $dns
        Assert-FileBytes $dns ($utf8.GetBytes($stock)) 'Second DNS pass changed the result'
    }
    $custom = $utf8.GetBytes("nameserver 192.0.2.53`r`nsearch example.invalid`r`n")
    [IO.File]::WriteAllBytes($dns, $custom)
    Normalize-GcDns $dns
    Assert-FileBytes $dns $custom 'Custom DNS was overwritten'
    $failed = $false
    try { Normalize-GcDns (Join-Path $proxy 'missing.conf') } catch { $failed = $true }
    if (-not $failed) { throw 'Missing DNS should fail before Docker starts' }

    $SingBoxExample = Join-Path $proxy 'sing-box.json.example'
    [IO.File]::Copy((Join-Path $repo 'proxy/sing-box.json.example'), $SingBoxExample)
    $path = Join-Path $proxy 'sing-box.json'
    New-GcProxyConfig $path '192.0.2.10' 17890
    $saved = [IO.File]::ReadAllBytes($path)
    $cfg = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($path))
    $out = @($cfg.outbounds | Where-Object tag -eq 'upstream-proxy')
    if ($out.Count -ne 1 -or $out[0].type -ne 'socks' -or $out[0].server -ne '192.0.2.10' -or
        $out[0].server_port -is [string] -or $out[0].server_port -ne 17890) {
        throw 'Custom server or port was not applied'
    }
    $tun = @($cfg.inbounds | Where-Object type -eq 'tun')
    if ($tun.Count -ne 1 -or $tun[0].address -notcontains '10.253.253.1/30') {
        throw 'Unexpected TUN subnet'
    }
    # Either rejecting an existing file or leaving it alone is acceptable.
    try { New-GcProxyConfig $path 'host.docker.internal' 7890 } catch { }
    Assert-FileBytes $path $saved 'Existing proxy settings were overwritten'
    $EnvFile = Join-Path $Root '.env'
    [IO.File]::WriteAllText($EnvFile, "DATA_DIR=`nDESKTOP_PORT=3007`n", $utf8)
    if ($null -eq (Get-EnvValue 'DATA_DIR') -or (Get-EnvValue 'DATA_DIR') -ne '' -or (Get-GcDesktopPort) -ne 3007) {
        throw 'Default internal storage or saved port was not recognized'
    }
    # No Docker engine or network required. Refuse ambiguous or public port mappings.
    function docker {
        if ($args[0] -ne 'port' -or $args[1] -ne 'gateway' -or $args[2] -ne '3000/tcp') { throw 'Unexpected Docker operation' }
        $script:LASTEXITCODE = 0
        return $script:portOutput
    }
    $script:portOutput = '127.0.0.1:3007'
    if ((Get-GcPublishedPort 'gateway') -ne 3007) { throw 'Expected published local port' }
    foreach ($invalid in '0.0.0.0:3007', '127.0.0.1:3007junk', '') {
        $script:portOutput = $invalid
        if ((Get-GcPublishedPort 'gateway') -ne 0) { throw 'Unsafe published port accepted' }
    }
    $script:portOutput = @('127.0.0.1:3007','0.0.0.0:3007')
    if ((Get-GcPublishedPort 'gateway') -ne 0) { throw 'Multiple bindings accepted' }
    Write-Host 'PASS Windows bootstrap DNS, proxy preservation, storage and port checks'
} finally {
    Remove-Item -LiteralPath $Root -Recurse -Force
}
