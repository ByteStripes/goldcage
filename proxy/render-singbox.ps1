# GoldCage 节点链接 / 订阅内容 → sing-box 1.14 纯全局配置生成器（Windows 原生 PowerShell 5.1+，零外部依赖）
# 用法：
#   powershell -NoProfile -ExecutionPolicy Bypass -File proxy\render-singbox.ps1 -Mode port -Port "7890" -Out "proxy\sing-box.json"
#   powershell -NoProfile -ExecutionPolicy Bypass -File proxy\render-singbox.ps1 -Mode node -Uri "vless://..." -Out "proxy\sing-box.json"
#   powershell -NoProfile -ExecutionPolicy Bypass -File proxy\render-singbox.ps1 -Mode node -SubFile "temp.txt" -List
#   powershell -NoProfile -ExecutionPolicy Bypass -File proxy\render-singbox.ps1 -Mode node -SubFile "temp.txt" -Select "1" -MixedOnly 18080 -Out "temp.json"
param(
    [ValidateSet('port', 'node')][string]$Mode = 'node',
    [string]$Port = '',
    [string]$Uri = '',
    [string]$SubFile = '',
    [string]$Select = '',
    [string]$Out = '',
    [switch]$List,
    [int]$MixedOnly = 0
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8

function New-JsonList([object[]]$Items) {
    $l = New-Object System.Collections.Generic.List[object]
    foreach ($it in $Items) { [void]$l.Add($it) }
    return ,$l
}

function Decode-UrlPart([string]$s) {
    if ($null -eq $s -or $s -eq '') { return '' }
    return [Uri]::UnescapeDataString(($s -replace '\+', ' '))
}

function Decode-Base64Any([string]$s) {
    if (-not $s) { return '' }
    $clean = ($s -replace '\s+', '') -replace '-', '+' -replace '_', '/'
    $rem = $clean.Length % 4
    if ($rem -gt 0) { $clean += ('=' * (4 - $rem)) }
    try {
        $bytes = [Convert]::FromBase64String($clean)
        return [Text.Encoding]::UTF8.GetString($bytes)
    } catch { return '' }
}

function Parse-QueryMap([string]$q) {
    $h = @{}
    if (-not $q) { return $h }
    foreach ($pair in ($q -split '&')) {
        if (-not $pair) { continue }
        $idx = $pair.IndexOf('=')
        if ($idx -ge 0) {
            $k = Decode-UrlPart $pair.Substring(0, $idx)
            $v = Decode-UrlPart $pair.Substring($idx + 1)
            $h[$k] = $v
        } else {
            $h[(Decode-UrlPart $pair)] = ''
        }
    }
    return $h
}

function Test-IpLiteral([string]$h) {
    return ($h -match '^\d{1,3}(\.\d{1,3}){3}$' -or $h.Contains(':'))
}

function Add-DomainResolver([System.Collections.IDictionary]$ob) {
    $srv = [string]$ob['server']
    if ($srv -eq 'host.docker.internal') {
        $ob['domain_resolver'] = 'hosts-dns'
    } elseif ($srv -and -not (Test-IpLiteral $srv)) {
        $ob['domain_resolver'] = 'bootstrap'
    }
}

function Split-HostPort([string]$hp) {
    if ($hp -match '^\[([^\]]+)\]:(\d+)$') { return @($Matches[1], [int]$Matches[2]) }
    if ($hp -match '^([^:]+):(\d+)$')      { return @($Matches[1], [int]$Matches[2]) }
    return @('', 0)
}

function Set-Transport([System.Collections.IDictionary]$ob, [string]$net, [System.Collections.IDictionary]$q) {
    $n = if ($net) { $net.ToLowerInvariant() } else { 'tcp' }
    if ($n -in @('ws', 'websocket')) {
        $tr = [ordered]@{ type = 'ws' }
        if ($q['path']) { $tr['path'] = [string]$q['path'] }
        $hostHdr = if ($q['host']) { [string]$q['host'] } elseif ($q['wsHost']) { [string]$q['wsHost'] } else { '' }
        if ($hostHdr) { $tr['headers'] = [ordered]@{ Host = $hostHdr } }
        $ob['transport'] = $tr
    } elseif ($n -eq 'grpc') {
        $tr = [ordered]@{ type = 'grpc' }
        $sn = if ($q['serviceName']) { [string]$q['serviceName'] } elseif ($q['path']) { [string]$q['path'] } else { '' }
        $sn = $sn.TrimStart('/')
        if ($sn) { $tr['service_name'] = $sn }
        $ob['transport'] = $tr
    } elseif ($n -eq 'httpupgrade') {
        $tr = [ordered]@{ type = 'httpupgrade' }
        if ($q['path']) { $tr['path'] = [string]$q['path'] }
        if ($q['host']) { $tr['host'] = [string]$q['host'] }
        $ob['transport'] = $tr
    } elseif ($n -in @('h2', 'http')) {
        $tr = [ordered]@{ type = 'http' }
        if ($q['path']) { $tr['path'] = [string]$q['path'] }
        if ($q['host']) { $tr['host'] = (New-JsonList @(([string]$q['host']) -split ',')) }
        $ob['transport'] = $tr
    }
}

function Set-Tls([System.Collections.IDictionary]$ob, [string]$sec, [string]$sni, [string]$fp, [string]$alpn, [bool]$insec, [string]$pbk, [string]$sid) {
    $s = if ($sec) { $sec.ToLowerInvariant() } else { '' }
    if ($s -notin @('tls', 'reality', 'xtls') -and -not $pbk) { return }
    $tls = [ordered]@{ enabled = $true }
    if ($sni) { $tls['server_name'] = $sni }
    if ($insec) { $tls['insecure'] = $true }
    if ($alpn) {
        $arr = @($alpn -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
        if ($arr.Count -gt 0) { $tls['alpn'] = (New-JsonList $arr) }
    }
    if ($s -eq 'reality' -or $pbk) {
        if (-not $fp) { $fp = 'chrome' }
        $rl = [ordered]@{ enabled = $true; public_key = $pbk }
        if ($sid) { $rl['short_id'] = $sid }
        $tls['reality'] = $rl
    }
    if ($fp) {
        $tls['utls'] = [ordered]@{ enabled = $true; fingerprint = $fp }
    }
    $ob['tls'] = $tls
}

function Parse-NodeUri([string]$line) {
    $t = $line.Trim()
    if (-not $t) { return $null }

    if ($t -match '(?i)^vmess://(.+)$') {
        $rest = $Matches[1]
        if (-not $rest.Contains('@')) {
            $raw = Decode-Base64Any $rest
            if (-not $raw) { return $null }
            try { $j = $raw | ConvertFrom-Json } catch { return $null }
            if (-not $j.add -or -not $j.port -or -not $j.id) { return $null }
            $ob = [ordered]@{
                type        = 'vmess'
                tag         = 'upstream-proxy'
                server      = [string]$j.add
                server_port = [int]$j.port
                uuid        = [string]$j.id
                security    = if ($j.scy) { [string]$j.scy } else { 'auto' }
                alter_id    = if ($j.aid) { [int]$j.aid } else { 0 }
            }
            Set-Transport $ob ([string]$j.net) @{ path = [string]$j.path; host = [string]$j.host; serviceName = [string]$j.path }
            $tlsVal = ([string]$j.tls).ToLowerInvariant()
            if ($tlsVal -in @('tls', '1', 'true')) {
                $sni = if ($j.sni) { [string]$j.sni } elseif ($j.host) { [string]$j.host } else { [string]$j.add }
                $ins = ($j.allowInsecure -eq $true -or "$($j.allowInsecure)" -eq '1')
                Set-Tls $ob 'tls' $sni ([string]$j.fp) ([string]$j.alpn) $ins '' ''
            }
            Add-DomainResolver $ob
            $nm = if ($j.ps) { [string]$j.ps } else { "$($j.add):$($j.port)" }
            return [pscustomobject]@{ Name = $nm; Proto = 'vmess'; Endpoint = "$($j.add):$($j.port)"; Outbound = $ob }
        }
    }

    if ($t -notmatch '^([A-Za-z0-9+.\-]+)://([^#]*)(?:#(.*))?$') { return $null }
    $scheme = $Matches[1].ToLowerInvariant()
    $body   = $Matches[2]
    $frag   = if ($Matches[3]) { Decode-UrlPart $Matches[3] } else { '' }
    $qIdx   = $body.IndexOf('?')
    $hier   = if ($qIdx -ge 0) { $body.Substring(0, $qIdx) } else { $body }
    $qStr   = if ($qIdx -ge 0) { $body.Substring($qIdx + 1) } else { '' }
    $hier   = $hier.TrimEnd('/')
    $q      = Parse-QueryMap $qStr

    if ($scheme -eq 'ss') {
        $method = ''; $pass = ''; $hostName = ''; $prt = 0
        $at = $hier.LastIndexOf('@')
        if ($at -gt 0) {
            $uinfo = $hier.Substring(0, $at)
            $hp = Split-HostPort $hier.Substring($at + 1)
            $hostName = $hp[0]; $prt = $hp[1]
            $uDec = Decode-UrlPart $uinfo
            if ($uDec.Contains(':')) {
                $ci = $uDec.IndexOf(':')
                $method = $uDec.Substring(0, $ci); $pass = $uDec.Substring($ci + 1)
            } else {
                $b = Decode-Base64Any $uinfo
                if ($b.Contains(':')) {
                    $ci = $b.IndexOf(':')
                    $method = $b.Substring(0, $ci); $pass = $b.Substring($ci + 1)
                }
            }
        } else {
            $b = Decode-Base64Any $hier
            $at2 = $b.LastIndexOf('@')
            if ($at2 -gt 0) {
                $up = $b.Substring(0, $at2)
                $hp = Split-HostPort $b.Substring($at2 + 1)
                $hostName = $hp[0]; $prt = $hp[1]
                $ci = $up.IndexOf(':')
                if ($ci -gt 0) { $method = $up.Substring(0, $ci); $pass = $up.Substring($ci + 1) }
            }
        }
        if (-not $hostName -or $prt -le 0 -or -not $method) { return $null }
        $ob = [ordered]@{ type = 'shadowsocks'; tag = 'upstream-proxy'; server = $hostName; server_port = $prt; method = $method; password = $pass }
        Add-DomainResolver $ob
        return [pscustomobject]@{ Name = $(if ($frag) { $frag } else { "${hostName}:$prt" }); Proto = 'ss'; Endpoint = "${hostName}:$prt"; Outbound = $ob }
    }

    if ($scheme -in @('vless', 'trojan', 'vmess')) {
        $at = $hier.LastIndexOf('@')
        if ($at -le 0) { return $null }
        $cred = Decode-UrlPart $hier.Substring(0, $at)
        $hp   = Split-HostPort $hier.Substring($at + 1)
        $hostName = $hp[0]; $prt = $hp[1]
        if (-not $hostName -or $prt -le 0 -or -not $cred) { return $null }
        $ob = [ordered]@{ type = $scheme; tag = 'upstream-proxy'; server = $hostName; server_port = $prt }
        if ($scheme -eq 'trojan') {
            $ob['password'] = $cred
        } else {
            $ob['uuid'] = $cred
            if ($scheme -eq 'vless' -and $q['flow']) { $ob['flow'] = [string]$q['flow'] }
            if ($scheme -eq 'vmess') { $ob['security'] = $(if ($q['encryption']) { [string]$q['encryption'] } else { 'auto' }); $ob['alter_id'] = 0 }
        }
        $sec = if ($q['security']) { [string]$q['security'] } elseif ($scheme -eq 'trojan') { 'tls' } elseif ($q['pbk']) { 'reality' } else { '' }
        $sni = if ($q['sni']) { [string]$q['sni'] } elseif ($q['peer']) { [string]$q['peer'] } elseif ($q['host']) { [string]$q['host'] } else { $hostName }
        $insVal = if ($q['allowInsecure']) { [string]$q['allowInsecure'] } elseif ($q['insecure']) { [string]$q['insecure'] } else { '0' }
        $ins = ($insVal -match '^(?i)(1|true|yes)$')
        Set-Tls $ob $sec $sni ([string]$q['fp']) ([string]$q['alpn']) $ins ([string]$q['pbk']) ([string]$q['sid'])
        Set-Transport $ob ([string]$q['type']) $q
        Add-DomainResolver $ob
        return [pscustomobject]@{ Name = $(if ($frag) { $frag } else { "${hostName}:$prt" }); Proto = $scheme; Endpoint = "${hostName}:$prt"; Outbound = $ob }
    }

    if ($scheme -in @('hysteria2', 'hy2')) {
        $at = $hier.LastIndexOf('@')
        $cred = if ($at -ge 0) { Decode-UrlPart $hier.Substring(0, $at) } else { '' }
        $hpPart = if ($at -ge 0) { $hier.Substring($at + 1) } else { $hier }
        $hp = Split-HostPort $hpPart
        $hostName = if ($hp[0]) { $hp[0] } else { $hpPart }
        $prt = $hp[1]
        $mport = if ($q['mport']) { [string]$q['mport'] } elseif ($q['ports']) { [string]$q['ports'] } else { '' }
        if (-not $hostName -or ($prt -le 0 -and -not $mport)) { return $null }
        if (-not $cred -and $q['auth']) { $cred = [string]$q['auth'] }
        $ob = [ordered]@{ type = 'hysteria2'; tag = 'upstream-proxy'; server = $hostName; password = $cred }
        if ($mport) {
            $ranges = @()
            foreach ($seg in ($mport -split ',')) {
                $s2 = ($seg -replace '\s+', '') -replace '-', ':'
                if ($s2 -match '^\d+$') { $ranges += "${s2}:${s2}" }
                elseif ($s2 -match '^\d+:\d+$') { $ranges += $s2 }
            }
            if ($ranges.Count -gt 0) { $ob['server_ports'] = (New-JsonList $ranges) } else { $ob['server_port'] = $(if ($prt -gt 0) { $prt } else { 443 }) }
        } else {
            $ob['server_port'] = $(if ($prt -gt 0) { $prt } else { 443 })
        }
        if ($q['obfs'] -eq 'salamander') {
            $ob['obfs'] = [ordered]@{ type = 'salamander'; password = [string]$q['obfs-password'] }
        }
        $sni = if ($q['sni']) { [string]$q['sni'] } elseif ($q['peer']) { [string]$q['peer'] } else { $hostName }
        $insVal = if ($q['insecure']) { [string]$q['insecure'] } elseif ($q['allowInsecure']) { [string]$q['allowInsecure'] } else { '0' }
        Set-Tls $ob 'tls' $sni '' ([string]$q['alpn']) ($insVal -match '^(?i)(1|true|yes)$') '' ''
        Add-DomainResolver $ob
        $epPort = if ($prt -gt 0) { $prt } elseif ($mport) { $mport } else { 443 }
        return [pscustomobject]@{ Name = $(if ($frag) { $frag } else { "${hostName}:$epPort" }); Proto = 'hysteria2'; Endpoint = "${hostName}:$epPort"; Outbound = $ob }
    }

    if ($scheme -eq 'tuic') {
        $at = $hier.LastIndexOf('@')
        if ($at -le 0) { return $null }
        $uinfo = $hier.Substring(0, $at)
        $hp = Split-HostPort $hier.Substring($at + 1)
        $hostName = $hp[0]; $prt = $hp[1]
        $ci = $uinfo.IndexOf(':')
        $uuid = if ($ci -ge 0) { Decode-UrlPart $uinfo.Substring(0, $ci) } else { Decode-UrlPart $uinfo }
        $pass = if ($ci -ge 0) { Decode-UrlPart $uinfo.Substring($ci + 1) } else { '' }
        if (-not $hostName -or $prt -le 0 -or -not $uuid) { return $null }
        $cc = if ($q['congestion_control']) { [string]$q['congestion_control'] } else { 'bbr' }
        $ob = [ordered]@{ type = 'tuic'; tag = 'upstream-proxy'; server = $hostName; server_port = $prt; uuid = $uuid; password = $pass; congestion_control = $cc }
        if ($q['udp_relay_mode']) { $ob['udp_relay_mode'] = [string]$q['udp_relay_mode'] }
        $sni = if ($q['sni']) { [string]$q['sni'] } else { $hostName }
        $insVal = if ($q['allow_insecure']) { [string]$q['allow_insecure'] } elseif ($q['insecure']) { [string]$q['insecure'] } else { '0' }
        $alpn = if ($q['alpn']) { [string]$q['alpn'] } else { 'h3' }
        Set-Tls $ob 'tls' $sni '' $alpn ($insVal -match '^(?i)(1|true|yes)$') '' ''
        Add-DomainResolver $ob
        return [pscustomobject]@{ Name = $(if ($frag) { $frag } else { "${hostName}:$prt" }); Proto = 'tuic'; Endpoint = "${hostName}:$prt"; Outbound = $ob }
    }

    if ($scheme -in @('socks5', 'socks', 'socks5h', 'http', 'https')) {
        $at = $hier.LastIndexOf('@')
        $user = ''; $pass = ''
        $hpPart = $hier
        if ($at -ge 0) {
            $uinfo = $hier.Substring(0, $at); $hpPart = $hier.Substring($at + 1)
            $ci = $uinfo.IndexOf(':')
            if ($ci -ge 0) { $user = Decode-UrlPart $uinfo.Substring(0, $ci); $pass = Decode-UrlPart $uinfo.Substring($ci + 1) }
            else {
                $b = Decode-Base64Any $uinfo
                $ci2 = $b.IndexOf(':')
                if ($ci2 -ge 0) { $user = $b.Substring(0, $ci2); $pass = $b.Substring($ci2 + 1) } else { $user = Decode-UrlPart $uinfo }
            }
        }
        $hp = Split-HostPort $hpPart
        $hostName = $hp[0]; $prt = $hp[1]
        if (-not $hostName -or $prt -le 0) { return $null }
        if ($hostName -in @('127.0.0.1', 'localhost')) { $hostName = 'host.docker.internal' }
        $isSocks = $scheme.StartsWith('socks')
        $ob = [ordered]@{ type = $(if ($isSocks) { 'socks' } else { 'http' }); tag = 'upstream-proxy'; server = $hostName; server_port = $prt }
        if ($isSocks) { $ob['version'] = '5' }
        if ($user) { $ob['username'] = $user }
        if ($pass) { $ob['password'] = $pass }
        if ($scheme -eq 'https') { $ob['tls'] = [ordered]@{ enabled = $true; server_name = $hostName } }
        Add-DomainResolver $ob
        return [pscustomobject]@{ Name = $(if ($frag) { $frag } else { "${hostName}:$prt" }); Proto = $ob['type']; Endpoint = "${hostName}:$prt"; Outbound = $ob }
    }

    return $null
}

function Convert-ClashMapToNode([hashtable]$kv, [hashtable]$nested) {
    $t = if ($kv['type']) { ([string]$kv['type']).ToLowerInvariant() } else { '' }
    $srv = [string]$kv['server']
    $prt = if ($kv['port']) { [int]$kv['port'] } else { 0 }
    if (-not $t -or -not $srv -or ($prt -le 0 -and -not $kv['ports'])) { return $null }
    $nm = if ($kv['name']) { [string]$kv['name'] } else { "${srv}:$prt" }

    if ($t -eq 'ss') {
        if (-not $kv['cipher']) { return $null }
        $ob = [ordered]@{ type = 'shadowsocks'; tag = 'upstream-proxy'; server = $srv; server_port = $prt; method = [string]$kv['cipher']; password = [string]$kv['password'] }
        Add-DomainResolver $ob
        return [pscustomobject]@{ Name = $nm; Proto = 'ss'; Endpoint = "${srv}:$prt"; Outbound = $ob }
    }
    if ($t -in @('vless', 'trojan', 'vmess')) {
        $ob = [ordered]@{ type = $t; tag = 'upstream-proxy'; server = $srv; server_port = $prt }
        if ($t -eq 'trojan') { $ob['password'] = [string]$kv['password'] }
        else {
            $ob['uuid'] = [string]$kv['uuid']
            if ($t -eq 'vless' -and $kv['flow']) { $ob['flow'] = [string]$kv['flow'] }
            if ($t -eq 'vmess') { $ob['security'] = $(if ($kv['cipher']) { [string]$kv['cipher'] } else { 'auto' }); $ob['alter_id'] = $(if ($kv['alterId']) { [int]$kv['alterId'] } else { 0 }) }
        }
        $ro = if ($nested['reality-opts']) { $nested['reality-opts'] } else { @{} }
        $pbk = [string]$ro['public-key']; $sid = [string]$ro['short-id']
        $tlsOn = ($t -eq 'trojan') -or ("$($kv['tls'])" -match '^(?i)(true|1|yes)$') -or ([bool]$pbk)
        if ($tlsOn) {
            $sec = if ($pbk) { 'reality' } else { 'tls' }
            $sni = if ($kv['servername']) { [string]$kv['servername'] } elseif ($kv['sni']) { [string]$kv['sni'] } else { $srv }
            $ins = ("$($kv['skip-cert-verify'])" -match '^(?i)(true|1|yes)$')
            Set-Tls $ob $sec $sni ([string]$kv['client-fingerprint']) '' $ins $pbk $sid
        }
        $wo = if ($nested['ws-opts']) { $nested['ws-opts'] } else { @{} }
        $go = if ($nested['grpc-opts']) { $nested['grpc-opts'] } else { @{} }
        Set-Transport $ob ([string]$kv['network']) @{ path = [string]$wo['path']; host = $(if ($wo['Host']) { [string]$wo['Host'] } else { [string]$kv['servername'] }); serviceName = [string]$go['grpc-service-name'] }
        Add-DomainResolver $ob
        return [pscustomobject]@{ Name = $nm; Proto = $t; Endpoint = "${srv}:$prt"; Outbound = $ob }
    }
    if ($t -eq 'hysteria2') {
        $ob = [ordered]@{ type = 'hysteria2'; tag = 'upstream-proxy'; server = $srv; password = [string]$kv['password'] }
        if ($kv['ports']) {
            $ranges = @()
            foreach ($seg in (([string]$kv['ports']) -split ',')) {
                $s2 = ($seg -replace '\s+', '') -replace '-', ':'
                if ($s2 -match '^\d+$') { $ranges += "${s2}:${s2}" } elseif ($s2 -match '^\d+:\d+$') { $ranges += $s2 }
            }
            if ($ranges.Count -gt 0) { $ob['server_ports'] = (New-JsonList $ranges) } else { $ob['server_port'] = $(if ($prt -gt 0) { $prt } else { 443 }) }
        } else { $ob['server_port'] = $prt }
        if ($kv['obfs'] -eq 'salamander') { $ob['obfs'] = [ordered]@{ type = 'salamander'; password = [string]$kv['obfs-password'] } }
        $sni = if ($kv['sni']) { [string]$kv['sni'] } else { $srv }
        $ins = ("$($kv['skip-cert-verify'])" -match '^(?i)(true|1|yes)$')
        Set-Tls $ob 'tls' $sni '' '' $ins '' ''
        Add-DomainResolver $ob
        return [pscustomobject]@{ Name = $nm; Proto = 'hysteria2'; Endpoint = "${srv}:$prt"; Outbound = $ob }
    }
    return $null
}

function Parse-SubscriptionText([string]$txt) {
    $t = ($txt -replace "^\uFEFF", '') -replace "\r\n", "`n"
    $nodes = New-Object System.Collections.Generic.List[object]

    if ($t -match '^\s*\{') {
        try {
            $j = $t | ConvertFrom-Json
            if ($j.outbounds) {
                foreach ($o in $j.outbounds) {
                    $ot = ([string]$o.type).ToLowerInvariant()
                    if (-not $ot -or $ot -in @('direct', 'block', 'dns', 'selector', 'urltest') -or -not $o.server) { continue }
                    $origTag = if ($o.tag) { [string]$o.tag } else { "$($o.server):$($o.server_port)" }
                    $o | Add-Member -NotePropertyName 'tag' -NotePropertyValue 'upstream-proxy' -Force
                    if ($o.PSObject.Properties['detour']) { $o.PSObject.Properties.Remove('detour') }
                    $srv = [string]$o.server
                    if ($srv -eq 'host.docker.internal') { $o | Add-Member -NotePropertyName 'domain_resolver' -NotePropertyValue 'hosts-dns' -Force }
                    elseif (-not (Test-IpLiteral $srv)) { $o | Add-Member -NotePropertyName 'domain_resolver' -NotePropertyValue 'bootstrap' -Force }
                    $nodes.Add([pscustomobject]@{ Name = $origTag; Proto = $ot; Endpoint = "${srv}:$($o.server_port)"; Outbound = $o })
                }
                if ($nodes.Count -gt 0) { return $nodes }
            }
        } catch { }
    }

    if ($t -notmatch '://' -and $t -notmatch '(?m)^\s*proxies\s*:') {
        $dec = Decode-Base64Any $t
        if ($dec -and ($dec -match '://' -or $dec -match 'proxies\s*:')) {
            $t = $dec -replace "\r\n", "`n"
        }
    }

    $inProxies = $false
    foreach ($rawLine in ($t -split "`n")) {
        $trimmed = $rawLine.Trim()
        if (-not $trimmed -or $trimmed.StartsWith('#')) { continue }
        if ($trimmed -match '^(?i)(vless|vmess|trojan|ss|hysteria2|hy2|tuic|socks5|socks5h|socks|http|https)://') {
            $n = Parse-NodeUri $trimmed
            if ($n) { $nodes.Add($n) }
            continue
        }
        if ($rawLine -match '^proxies\s*:') { $inProxies = $true; continue }
        if ($inProxies) {
            if ($rawLine -match '^[A-Za-z0-9_\-]+\s*:') { $inProxies = $false; continue }
            if ($trimmed -match '^-\s*\{(.*)\}\s*$') {
                $inner = $Matches[1]
                $nested = @{}
                $inner = [regex]::Replace($inner, '([a-zA-Z0-9_\-]+)\s*:\s*\{([^{}]*)\}', {
                    param($m)
                    $nh = @{}
                    foreach ($p in ($m.Groups[2].Value -split ',')) {
                        if ($p -match '^\s*([a-zA-Z0-9_\-]+)\s*:\s*(.*?)\s*$') { $nh[$Matches[1]] = $Matches[2].Trim("'", '"') }
                    }
                    $nested[$m.Groups[1].Value] = $nh
                    return ''
                })
                $inner = $inner -replace '\[[^\]]*\]', ''
                $kv = @{}
                foreach ($p in ($inner -split ',')) {
                    if ($p -match '^\s*([a-zA-Z0-9_\-]+)\s*:\s*(.*?)\s*$') { $kv[$Matches[1]] = $Matches[2].Trim("'", '"') }
                }
                $n = Convert-ClashMapToNode $kv $nested
                if ($n) { $nodes.Add($n) }
            }
        }
    }
    return $nodes
}

$chosen = $null
if ($Mode -eq 'port') {
    $s = ($Port.Trim() -replace '^[A-Za-z0-9+.\-]+://', '').TrimEnd('/')
    $hostName = ''; $prt = 0
    if ($s -match '^(\d{1,5})$') { $hostName = 'host.docker.internal'; $prt = [int]$Matches[1] }
    elseif ($s -match '^([A-Za-z0-9.\-]+):(\d{1,5})$') {
        $hostName = $Matches[1]; $prt = [int]$Matches[2]
        if ($hostName -in @('127.0.0.1', 'localhost')) { $hostName = 'host.docker.internal' }
    } else { throw "端口格式无效：$Port" }
    if ($prt -lt 1 -or $prt -gt 65535) { throw "端口超出范围：$prt" }
    $ob = [ordered]@{ type = 'socks'; tag = 'upstream-proxy'; server = $hostName; server_port = $prt; version = '5' }
    Add-DomainResolver $ob
    $chosen = [pscustomobject]@{ Name = "${hostName}:$prt"; Proto = 'socks5'; Endpoint = "${hostName}:$prt"; Outbound = $ob }
} else {
    $txt = if ($SubFile) { [IO.File]::ReadAllText($SubFile, [Text.Encoding]::UTF8) } else { $Uri }
    $nodes = Parse-SubscriptionText $txt
    if ($nodes.Count -eq 0) {
        throw "未能从输入链接或订阅中解析出任何有效节点（支持 vless / hy2 / hysteria2 / trojan / vmess / ss / tuic / socks5 / Base64 订阅 / Clash YAML / sing-box JSON）"
    }
    if ($List) {
        for ($i = 0; $i -lt $nodes.Count; $i++) {
            $n = $nodes[$i]
            $nm = ($n.Name -replace '[\t\r\n]+', ' ')
            Write-Output "$($i + 1)`t$($n.Proto)`t$($n.Endpoint)`t$nm"
        }
        exit 0
    }
    if ($Select) {
        $idx = 0
        if ([int]::TryParse($Select, [ref]$idx) -and $idx -ge 1 -and $idx -le $nodes.Count) {
            $chosen = $nodes[$idx - 1]
        } else {
            $kw = $Select.ToLowerInvariant()
            $chosen = $nodes | Where-Object { $_.Name.ToLowerInvariant().Contains($kw) -or $_.Endpoint.ToLowerInvariant().Contains($kw) } | Select-Object -First 1
            if (-not $chosen) { throw "在订阅中未找到匹配「$Select」的节点" }
        }
    } else {
        $chosen = $nodes[0]
    }
}

$inbObj = if ($MixedOnly -gt 0) {
    [ordered]@{ type = 'mixed'; tag = 'mixed-in'; listen = '0.0.0.0'; listen_port = $MixedOnly }
} else {
    [ordered]@{
        type                  = 'tun'
        tag                   = 'tun-in'
        interface_name        = 'tun0'
        address               = (New-JsonList @('10.253.253.1/30'))
        auto_route            = $true
        strict_route          = $true
        stack                 = 'gvisor'
        route_exclude_address = (New-JsonList @('127.0.0.0/8', '172.16.0.0/12', '192.168.65.0/24'))
    }
}

$cfg = [ordered]@{
    log = [ordered]@{ level = 'warn'; timestamp = $true }
    dns = [ordered]@{
        servers = (New-JsonList @(
            [ordered]@{ tag = 'remote';    type = 'https'; server = '1.1.1.1'; detour = 'upstream-proxy' },
            [ordered]@{ tag = 'hosts-dns'; type = 'hosts' },
            [ordered]@{ tag = 'bootstrap'; type = 'https'; server = '223.5.5.5' }
        ))
        rules      = (New-JsonList @( [ordered]@{ domain = (New-JsonList @('host.docker.internal')); server = 'hosts-dns' } ))
        final      = 'remote'
        strategy   = 'ipv4_only'
        optimistic = [ordered]@{ enabled = $true; timeout = '1h' }
    }
    inbounds  = (New-JsonList @( $inbObj ))
    outbounds = (New-JsonList @( $chosen.Outbound ))
    route     = [ordered]@{
        auto_detect_interface   = $true
        default_mark            = 666
        default_domain_resolver = 'bootstrap'
        rules                   = (New-JsonList @(
            [ordered]@{ action = 'sniff' },
            [ordered]@{ protocol = 'dns'; action = 'hijack-dns' }
        ))
        final = 'upstream-proxy'
    }
}

$jsonOut = $cfg | ConvertTo-Json -Depth 16
if ($Out) {
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [IO.File]::WriteAllText($Out, ($jsonOut + "`n"), $utf8NoBom)
    $nm = ($chosen.Name -replace '[\t\r\n]+', ' ')
    Write-Output "$($chosen.Proto)`t$($chosen.Endpoint)`t$nm"
} else {
    Write-Output $jsonOut
}
