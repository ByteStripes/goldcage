#Requires -Version 5.1
# Offline regression. Requires Docker Compose v2 for config rendering only.
# No Docker containers, networks or volumes are created, started or stopped.
$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
. (Join-Path $Root 'windows/GoldCage.Guest.ps1')
$tokens = $errors = $null
$ast = [Management.Automation.Language.Parser]::ParseFile(
    (Join-Path $Root 'windows/goldcage.ps1'), [ref]$tokens, [ref]$errors)
if ($errors.Count) { throw $errors[0].Message }
foreach ($scriptPath in 'windows/GoldCage.Instances.ps1','launcher/server.ps1','proxy/render-singbox.ps1') {
    $null = [Management.Automation.Language.Parser]::ParseFile(
        (Join-Path $Root $scriptPath), [ref]$tokens, [ref]$errors)
    if ($errors.Count) { throw "$scriptPath  $($errors[0].Message)" }
}
$menu = $ast.EndBlock.Statements | Where-Object { $_.Name -eq 'Select-GcDesktop' }
. ([scriptblock]::Create($menu.Extent.Text))
function Read-Host { return $script:answer }
$choices = @{ '1'='personal'; '2'='guest'; '3'='both'; '4'='stopGuest'; '5'='panel'; 'Q'='quit'; ''='personal' }
foreach ($answer in $choices.Keys) {
    if ((Select-GcDesktop) -cne $choices[$answer]) { throw "Unexpected menu action for '$answer'" }
}

$local = 'http://127.0.0.1:13001'
if ((Get-GcGuestOrigins '') -cne $local) { throw 'Default origin must be local only' }
$origins = Get-GcGuestOrigins 'https://Guest.Example.org:8443/'
if ($origins -cne "https://guest.example.org:8443,$local" -or
    (Get-GcGuestOrigins 'https://192.0.2.1:443') -cne "https://192.0.2.1,$local") { throw 'Bad origin normalization' }
foreach ($bad in 'http://example.org','https://a:0','https://a:99999','https://user@a','https://a/file',
    'https://*.example.org','*','https://a?key','https://a#fragment','https://a,https://b','https://a"') {
    $rejected = $false
    try { $null = Get-GcGuestOrigins $bad } catch { $rejected = $true }
    if (-not $rejected) { throw "Unexpected accepted origin: $bad" }
}

$folder = Join-Path ([IO.Path]::GetTempPath()) ('GC guest test ' + [guid]::NewGuid().ToString('N'))
$image = 'sha256:' + ('c' * 64)
try {
    New-GcGuestSpec $folder $image $origins
    $render = & docker compose --project-directory $folder --env-file (Join-Path $folder 'guest.env') -f (Join-Path $folder 'guest-compose.yaml') -p goldcage-guest config --format json
    if ($LASTEXITCODE -ne 0) { throw 'Could not validate guest Compose' }
    # PS 5.1 cannot deserialize two JSON keys differing only in case.
    # Keep both proxy values for the assertions below.
    $json = ($render -join "`n") -creplace '"([a-z]+_proxy)"\s*:', '"lower_$1":'
    $spec = ConvertFrom-Json -InputObject $json
    $desktop = $spec.services.desktop
    $guard = $spec.services.guard
    $envList = $desktop.environment
    if ($spec.name -cne 'goldcage-guest' -or $desktop.image -cne $image -or
        $desktop.network_mode -cne 'service:guard' -or $desktop.privileged -or $guard.privileged -or
        $desktop.ports -or $desktop.cap_add -or $desktop.cap_drop -cnotcontains 'NET_RAW' -or
        $desktop.security_opt -cnotcontains 'no-new-privileges=true' -or
        $desktop.restart -cne 'no' -or $guard.restart -cne 'no' -or -not $guard.read_only -or
        $guard.ports.Count -ne 1 -or $guard.ports[0].host_ip -cne '127.0.0.1' -or
        $guard.ports[0].published -ne 13001 -or $guard.ports[0].target -ne 3000 -or
        $guard.volumes -or $desktop.volumes.Count -ne 1 -or $desktop.volumes[0].target -cne '/config' -or
        $desktop.volumes[0].type -cne 'volume' -or $desktop.volumes[0].source -cne 'profile' -or
        $spec.volumes.profile.name -cne 'goldcage_guest_profile' -or $envList.HOSTRUN_ENABLED -cne '0' -or
        $envList.SELKIES_ALLOWED_ORIGINS -cne $origins -or $envList.SELKIES_ENABLE_CLIPBOARD -cne 'false' -or
        $envList.START_DOCKER -cne 'false' -or $envList.SELKIES_COMMAND_ENABLED -cne 'false') {
        throw 'Guest services must use an isolated data volume, gateway and local port'
    }
    foreach ($field in $envList.PSObject.Properties) {
        if ($field.Name -match '_proxy$' -and $field.Value) { throw 'Guest must not inherit a personal proxy' }
    }
    $rules = [IO.File]::ReadAllText((Join-Path $folder 'guard/guest.nft'))
    foreach ($required in 'policy drop','10.0.0.0/8','172.16.0.0/12','192.168.0.0/16','tcp dport { 80, 443 }') {
        if (-not $rules.Contains($required)) { throw "Missing guest filter rule $required" }
    }
} finally {
    if ([IO.Directory]::Exists($folder)) { [IO.Directory]::Delete($folder,$true) }
}

# Fake only the launcher boundary for a stop operation. Never call the Docker engine.
function Get-GcGuestId([string]$Name) { return $Name }
function Test-GcRunning { return $true }
$script:stopped = @()
function Invoke-GcGuestDocker([string[]]$Arguments) {
    if ($Arguments[0] -cne 'stop') { throw 'Unexpected Docker request' }
    $script:stopped += $Arguments[-1]
}
Start-GcGuestDesktop -Stop
if (($stopped -join ',') -cne 'goldcage-guest-desktop,goldcage-guest-net') { throw 'Wrong stop order or project' }
Write-Host 'PASS guest menu, origins, Compose isolation, firewall configuration and independent stop'
