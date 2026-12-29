#!/usr/bin/perl
# GoldCage 节点链接 / 订阅内容 → sing-box 1.14 纯全局配置生成器（macOS / Linux 原生 Perl，零第三方依赖）
# 支持：
#   1) 本机/局域网端口模式：--mode port --port 7890 | 192.168.1.10:7890
#   2) 独立节点/订阅模式：  --mode node (--uri <链接> | --sub-file <订阅文件>) [--select <序号或关键字>] [--list]
#   3) 临时测试/构建桥接：  [--mixed-only <监听端口>]（仅开 mixed HTTP+SOCKS5 入站供宿主机探测/docker build 用；默认写纯 tun0 全局模式）
use strict;
use warnings;
use utf8;
use JSON::PP qw(encode_json decode_json);
use MIME::Base64 qw(decode_base64);

binmode(STDOUT, ':utf8');
binmode(STDERR, ':utf8');
utf8::decode($_) for @ARGV;

my ($mode, $port_spec, $uri_arg, $sub_file, $select, $out_file, $list_only, $mixed_only) =
   ('node', '', '', '', '', '', 0, 0);

while (@ARGV) {
    my $a = shift @ARGV;
    if    ($a eq '--mode')       { $mode       = shift(@ARGV) // ''; }
    elsif ($a eq '--port')       { $port_spec  = shift(@ARGV) // ''; }
    elsif ($a eq '--uri')        { $uri_arg    = shift(@ARGV) // ''; }
    elsif ($a eq '--sub-file')   { $sub_file   = shift(@ARGV) // ''; }
    elsif ($a eq '--select')     { $select     = shift(@ARGV) // ''; }
    elsif ($a eq '--out')        { $out_file   = shift(@ARGV) // ''; }
    elsif ($a eq '--list')       { $list_only  = 1; }
    elsif ($a eq '--mixed-only') { $mixed_only = int(shift(@ARGV) // 1080); }
    else { die "未知参数: $a\n"; }
}

sub url_decode {
    my ($s) = @_;
    return '' unless defined $s;
    $s =~ tr/+/ /;
    $s =~ s/%([0-9A-Fa-f]{2})/chr(hex($1))/eg;
    my $out = $s;
    utf8::decode($out);
    return $out;
}

sub b64_decode_any {
    my ($s) = @_;
    return '' unless defined $s;
    $s =~ s/\s+//g;
    $s =~ tr/-_/+\//;
    my $rem = length($s) % 4;
    $s .= ('=' x (4 - $rem)) if $rem;
    my $dec = eval { decode_base64($s) };
    return defined($dec) ? $dec : '';
}

sub parse_query {
    my ($q) = @_;
    my %h;
    return \%h unless defined $q && length $q;
    for my $pair (split /&/, $q) {
        next unless length $pair;
        my ($k, $v) = split /=/, $pair, 2;
        $h{url_decode($k)} = defined($v) ? url_decode($v) : '';
    }
    return \%h;
}

sub is_ip_literal {
    my ($h) = @_;
    return 1 if $h =~ /^\d{1,3}(?:\.\d{1,3}){3}$/;
    return 1 if $h =~ /:/;
    return 0;
}

sub attach_resolver {
    my ($ob) = @_;
    my $srv = $ob->{server} // '';
    if ($srv eq 'host.docker.internal') {
        $ob->{domain_resolver} = 'hosts-dns';
    } elsif (length($srv) && !is_ip_literal($srv)) {
        $ob->{domain_resolver} = 'bootstrap';
    }
    return $ob;
}

sub parse_host_port {
    my ($hp) = @_;
    if ($hp =~ /^\[([^\]]+)\]:(\d+)$/) { return ($1, int($2)); }
    if ($hp =~ /^([^:]+):(\d+)$/)      { return ($1, int($2)); }
    return ('', 0);
}

sub apply_transport {
    my ($ob, $net, $q) = @_;
    $net = lc($net // 'tcp');
    if ($net eq 'ws' || $net eq 'websocket') {
        my %tr = (type => 'ws');
        $tr{path} = $q->{path} if defined $q->{path} && length $q->{path};
        my $host = $q->{host} // $q->{wsHost} // '';
        $tr{headers} = { Host => $host } if length $host;
        $ob->{transport} = \%tr;
    } elsif ($net eq 'grpc') {
        my %tr = (type => 'grpc');
        my $sn = $q->{serviceName} // $q->{path} // '';
        $sn =~ s#^/##;
        $tr{service_name} = $sn if length $sn;
        $ob->{transport} = \%tr;
    } elsif ($net eq 'httpupgrade') {
        my %tr = (type => 'httpupgrade');
        $tr{path} = $q->{path} if defined $q->{path} && length $q->{path};
        $tr{host} = $q->{host} if defined $q->{host} && length $q->{host};
        $ob->{transport} = \%tr;
    } elsif ($net eq 'h2' || $net eq 'http') {
        my %tr = (type => 'http');
        $tr{path} = $q->{path} if defined $q->{path} && length $q->{path};
        $tr{host} = [ split /,/, $q->{host} ] if defined $q->{host} && length $q->{host};
        $ob->{transport} = \%tr;
    }
}

sub apply_tls {
    my ($ob, $sec, $sni, $fp, $alpn_str, $insecure, $pbk, $sid) = @_;
    $sec = lc($sec // '');
    return unless $sec eq 'tls' || $sec eq 'reality' || $sec eq 'xtls' || length($pbk // '');
    my %tls = (enabled => JSON::PP::true);
    $tls{server_name} = $sni if defined $sni && length $sni;
    $tls{insecure} = JSON::PP::true if $insecure;
    if (defined $alpn_str && length $alpn_str) {
        my @a = grep { length $_ } map { s/^\s+|\s+$//gr } split /,/, $alpn_str;
        $tls{alpn} = \@a if @a;
    }
    if ($sec eq 'reality' || length($pbk // '')) {
        $fp = 'chrome' unless defined $fp && length $fp;
        my %rl = (enabled => JSON::PP::true, public_key => ($pbk // ''));
        $rl{short_id} = $sid if defined $sid && length $sid;
        $tls{reality} = \%rl;
    }
    if (defined $fp && length $fp) {
        $tls{utls} = { enabled => JSON::PP::true, fingerprint => $fp };
    }
    $ob->{tls} = \%tls;
}

sub parse_uri {
    my ($line) = @_;
    $line =~ s/^\s+|\s+$//g;
    return undef unless length $line;

    if ($line =~ m{^vmess://(.+)$}i) {
        my $rest = $1;
        if ($rest !~ /\@/) {
            my $raw = b64_decode_any($rest);
            utf8::decode($raw);
            my $j = eval { decode_json($raw) };
            return undef unless ref($j) eq 'HASH' && $j->{add} && $j->{port} && $j->{id};
            my $name = $j->{ps} // "$j->{add}:$j->{port}";
            my %ob = (
                type        => 'vmess',
                tag         => 'upstream-proxy',
                server      => "$j->{add}",
                server_port => int($j->{port}),
                uuid        => "$j->{id}",
                security    => ($j->{scy} && length($j->{scy})) ? "$j->{scy}" : 'auto',
                alter_id    => int($j->{aid} // 0),
            );
            my $net = lc($j->{net} // 'tcp');
            apply_transport(\%ob, $net, {
                path        => $j->{path} // '',
                host        => $j->{host} // '',
                serviceName => $j->{path} // '',
            });
            my $tls_on = lc($j->{tls} // '');
            if ($tls_on eq 'tls' || $tls_on eq '1' || $tls_on eq 'true') {
                my $sni = $j->{sni} || $j->{host} || $j->{add};
                my $insec = ($j->{allowInsecure} || $j->{insecure}) ? 1 : 0;
                apply_tls(\%ob, 'tls', $sni, $j->{fp} // '', $j->{alpn} // '', $insec, '', '');
            }
            attach_resolver(\%ob);
            return { name => $name, proto => 'vmess', endpoint => "$ob{server}:$ob{server_port}", outbound => \%ob };
        }
    }

    return undef unless $line =~ m{^([a-zA-Z0-9+.-]+)://([^#]*)(?:#(.*))?$};
    my ($scheme, $body, $frag) = (lc($1), $2, defined($3) ? url_decode($3) : '');
    my ($hier, $query_str) = split /\?/, $body, 2;
    $hier =~ s{/$}{};
    my $q = parse_query($query_str // '');

    if ($scheme eq 'ss') {
        my ($method, $pass, $host, $port);
        if ($hier =~ /^(.*)\@([^@]+)$/) {
            my ($uinfo, $hp) = ($1, $2);
            ($host, $port) = parse_host_port($hp);
            my $u_dec = url_decode($uinfo);
            if ($u_dec =~ /^([^:]+):(.*)$/) {
                ($method, $pass) = ($1, $2);
            } else {
                my $b = b64_decode_any($uinfo);
                utf8::decode($b);
                ($method, $pass) = split /:/, $b, 2;
            }
        } else {
            my $b = b64_decode_any($hier);
            utf8::decode($b);
            if ($b =~ /^(.*)\@([^@]+)$/) {
                my ($up, $hp) = ($1, $2);
                ($method, $pass) = split /:/, $up, 2;
                ($host, $port) = parse_host_port($hp);
            }
        }
        return undef unless $host && $port && $method && defined($pass);
        my %ob = (
            type        => 'shadowsocks',
            tag         => 'upstream-proxy',
            server      => $host,
            server_port => $port,
            method      => $method,
            password    => $pass,
        );
        attach_resolver(\%ob);
        return { name => ($frag || "$host:$port"), proto => 'ss', endpoint => "$host:$port", outbound => \%ob };
    }

    if ($scheme eq 'vless' || $scheme eq 'trojan' || $scheme eq 'vmess') {
        return undef unless $hier =~ /^(.*)\@([^@]+)$/;
        my ($cred, $hp) = (url_decode($1), $2);
        my ($host, $port) = parse_host_port($hp);
        return undef unless $host && $port && length($cred);
        my %ob = (
            type        => $scheme,
            tag         => 'upstream-proxy',
            server      => $host,
            server_port => $port,
        );
        if ($scheme eq 'trojan') {
            $ob{password} = $cred;
        } else {
            $ob{uuid} = $cred;
            if ($scheme eq 'vless' && $q->{flow} && length($q->{flow})) {
                $ob{flow} = $q->{flow};
            }
            if ($scheme eq 'vmess') {
                $ob{security} = $q->{encryption} || 'auto';
                $ob{alter_id} = 0;
            }
        }
        my $sec = $q->{security} // ($scheme eq 'trojan' ? 'tls' : '');
        $sec = 'reality' if !$sec && $q->{pbk};
        my $sni = $q->{sni} // $q->{peer} // $q->{host} // $host;
        my $insec = (($q->{allowInsecure} // $q->{insecure} // '0') =~ /^(1|true|yes)$/i) ? 1 : 0;
        apply_tls(\%ob, $sec, $sni, $q->{fp} // '', $q->{alpn} // '', $insec, $q->{pbk} // '', $q->{sid} // '');
        apply_transport(\%ob, $q->{type} // 'tcp', $q);
        attach_resolver(\%ob);
        return { name => ($frag || "$host:$port"), proto => $scheme, endpoint => "$host:$port", outbound => \%ob };
    }

    if ($scheme eq 'hysteria2' || $scheme eq 'hy2') {
        my ($cred, $hp) = ('', $hier);
        if ($hier =~ /^(.*)\@([^@]+)$/) { ($cred, $hp) = (url_decode($1), $2); }
        my ($host, $port) = parse_host_port($hp);
        return undef unless $host && ($port || $q->{mport} || $q->{ports});
        $cred = $q->{auth} // '' unless length $cred;
        my %ob = (
            type     => 'hysteria2',
            tag      => 'upstream-proxy',
            server   => $host,
            password => $cred,
        );
        my $mport = $q->{mport} // $q->{ports} // '';
        if (length $mport) {
            my @ranges;
            for my $seg (split /,/, $mport) {
                $seg =~ s/\s+//g;
                $seg =~ s/-/:/g;
                if ($seg =~ /^\d+$/) { push @ranges, "$seg:$seg"; }
                elsif ($seg =~ /^\d+:\d+$/) { push @ranges, $seg; }
            }
            if (@ranges) { $ob{server_ports} = \@ranges; }
            else         { $ob{server_port}  = $port || 443; }
        } else {
            $ob{server_port} = $port || 443;
        }
        if (($q->{obfs} // '') eq 'salamander') {
            $ob{obfs} = { type => 'salamander', password => ($q->{'obfs-password'} // '') };
        }
        my $sni = $q->{sni} // $q->{peer} // $host;
        my $insec = (($q->{insecure} // $q->{allowInsecure} // '0') =~ /^(1|true|yes)$/i) ? 1 : 0;
        apply_tls(\%ob, 'tls', $sni, '', $q->{alpn} // '', $insec, '', '');
        attach_resolver(\%ob);
        my $ep_port = $port || $mport || 443;
        return { name => ($frag || "$host:$ep_port"), proto => 'hysteria2', endpoint => "$host:$ep_port", outbound => \%ob };
    }

    if ($scheme eq 'tuic') {
        return undef unless $hier =~ /^(.*)\@([^@]+)$/;
        my ($uinfo, $hp) = ($1, $2);
        my ($uuid, $pass) = map { url_decode($_) } split /:/, $uinfo, 2;
        my ($host, $port) = parse_host_port($hp);
        return undef unless $host && $port && $uuid;
        my %ob = (
            type               => 'tuic',
            tag                => 'upstream-proxy',
            server             => $host,
            server_port        => $port,
            uuid               => $uuid,
            password           => ($pass // ''),
            congestion_control => ($q->{congestion_control} || 'bbr'),
        );
        $ob{udp_relay_mode} = $q->{udp_relay_mode} if $q->{udp_relay_mode};
        my $sni = $q->{sni} // $host;
        my $insec = (($q->{allow_insecure} // $q->{insecure} // '0') =~ /^(1|true|yes)$/i) ? 1 : 0;
        apply_tls(\%ob, 'tls', $sni, '', $q->{alpn} // 'h3', $insec, '', '');
        attach_resolver(\%ob);
        return { name => ($frag || "$host:$port"), proto => 'tuic', endpoint => "$host:$port", outbound => \%ob };
    }

    if ($scheme eq 'socks5' || $scheme eq 'socks' || $scheme eq 'socks5h' || $scheme eq 'http' || $scheme eq 'https') {
        my ($user, $pass, $hp) = ('', '', $hier);
        if ($hier =~ /^(.*)\@([^@]+)$/) {
            my $uinfo = $1; $hp = $2;
            if ($uinfo =~ /^([^:]+):(.*)$/) {
                ($user, $pass) = (url_decode($1), url_decode($2));
            } else {
                my $b = b64_decode_any($uinfo);
                if ($b =~ /^([^:]+):(.*)$/) { ($user, $pass) = ($1, $2); }
                else { $user = url_decode($uinfo); }
            }
        }
        my ($host, $port) = parse_host_port($hp);
        return undef unless $host && $port;
        $host = 'host.docker.internal' if $host eq '127.0.0.1' || $host eq 'localhost';
        my $is_socks = ($scheme =~ /^socks/);
        my %ob = (
            type        => ($is_socks ? 'socks' : 'http'),
            tag         => 'upstream-proxy',
            server      => $host,
            server_port => $port,
        );
        $ob{version}  = '5'   if $is_socks;
        $ob{username} = $user if length $user;
        $ob{password} = $pass if length $pass;
        if ($scheme eq 'https') {
            $ob{tls} = { enabled => JSON::PP::true, server_name => $host };
        }
        attach_resolver(\%ob);
        return { name => ($frag || "$host:$port"), proto => $ob{type}, endpoint => "$host:$port", outbound => \%ob };
    }

    return undef;
}

# 解析 Clash / Mihomo YAML 订阅里的行内字典节点：- { name: ..., type: ..., server: ..., port: ... }
sub parse_clash_flow_map {
    my ($inner) = @_;
    my %kv;
    # 先抽嵌套小对象（reality-opts / ws-opts / grpc-opts）
    my %nested;
    while ($inner =~ s/([a-zA-Z0-9_-]+)\s*:\s*\{([^{}]*)\}//) {
        my ($nk, $nv) = ($1, $2);
        my %nh;
        for my $p (split /,/, $nv) {
            if ($p =~ /^\s*([a-zA-Z0-9_-]+)\s*:\s*(.*?)\s*$/) {
                my ($k, $v) = ($1, $2);
                $v =~ s/^['"]|['"]$//g;
                $nh{$k} = $v;
            }
        }
        $nested{$nk} = \%nh;
    }
    $inner =~ s/\[[^\]]*\]//g;
    for my $p (split /,/, $inner) {
        if ($p =~ /^\s*([a-zA-Z0-9_-]+)\s*:\s*(.*?)\s*$/) {
            my ($k, $v) = ($1, $2);
            $v =~ s/^['"]|['"]$//g;
            $kv{$k} = $v;
        }
    }
    return clash_hash_to_node(\%kv, \%nested);
}

sub clash_hash_to_node {
    my ($kv, $nested) = @_;
    my $t = lc($kv->{type} // '');
    my $srv = $kv->{server} // '';
    my $prt = int($kv->{port} // 0);
    return undef unless $t && $srv && ($prt > 0 || $kv->{ports});
    my $name = $kv->{name} // "$srv:$prt";

    if ($t eq 'ss') {
        my %ob = (
            type        => 'shadowsocks',
            tag         => 'upstream-proxy',
            server      => $srv,
            server_port => $prt,
            method      => ($kv->{cipher} // ''),
            password    => ($kv->{password} // ''),
        );
        return undef unless $ob{method};
        attach_resolver(\%ob);
        return { name => $name, proto => 'ss', endpoint => "$srv:$prt", outbound => \%ob };
    }
    if ($t eq 'vless' || $t eq 'trojan' || $t eq 'vmess') {
        my %ob = (type => $t, tag => 'upstream-proxy', server => $srv, server_port => $prt);
        if ($t eq 'trojan') {
            $ob{password} = $kv->{password} // '';
        } else {
            $ob{uuid} = $kv->{uuid} // '';
            $ob{flow} = $kv->{flow} if $t eq 'vless' && $kv->{flow};
            if ($t eq 'vmess') {
                $ob{security} = $kv->{cipher} || 'auto';
                $ob{alter_id} = int($kv->{alterId} // 0);
            }
        }
        my $ro = $nested->{'reality-opts'} // {};
        my $pbk = $ro->{'public-key'} // '';
        my $sid = $ro->{'short-id'} // '';
        my $tls_on = ($t eq 'trojan') || (($kv->{tls} // '') =~ /^(true|1|yes)$/i) || length($pbk);
        if ($tls_on) {
            my $sec = length($pbk) ? 'reality' : 'tls';
            my $sni = $kv->{servername} // $kv->{sni} // $srv;
            my $fp  = $kv->{'client-fingerprint'} // '';
            my $ins = (($kv->{'skip-cert-verify'} // '') =~ /^(true|1|yes)$/i) ? 1 : 0;
            apply_tls(\%ob, $sec, $sni, $fp, '', $ins, $pbk, $sid);
        }
        my $net = lc($kv->{network} // 'tcp');
        my $wo = $nested->{'ws-opts'} // {};
        my $go = $nested->{'grpc-opts'} // {};
        apply_transport(\%ob, $net, {
            path        => ($wo->{path} // ''),
            host        => ($wo->{Host} // $kv->{servername} // ''),
            serviceName => ($go->{'grpc-service-name'} // ''),
        });
        attach_resolver(\%ob);
        return { name => $name, proto => $t, endpoint => "$srv:$prt", outbound => \%ob };
    }
    if ($t eq 'hysteria2') {
        my %ob = (type => 'hysteria2', tag => 'upstream-proxy', server => $srv, password => ($kv->{password} // ''));
        if ($kv->{ports}) {
            my @r;
            for my $seg (split /,/, $kv->{ports}) {
                $seg =~ s/\s+//g; $seg =~ s/-/:/g;
                push @r, ($seg =~ /^\d+$/) ? "$seg:$seg" : $seg if $seg =~ /^\d+(?::\d+)?$/;
            }
            if (@r) { $ob{server_ports} = \@r; } else { $ob{server_port} = $prt || 443; }
        } else {
            $ob{server_port} = $prt;
        }
        if (($kv->{obfs} // '') eq 'salamander') {
            $ob{obfs} = { type => 'salamander', password => ($kv->{'obfs-password'} // '') };
        }
        my $sni = $kv->{sni} // $srv;
        my $ins = (($kv->{'skip-cert-verify'} // '') =~ /^(true|1|yes)$/i) ? 1 : 0;
        apply_tls(\%ob, 'tls', $sni, '', '', $ins, '', '');
        attach_resolver(\%ob);
        return { name => $name, proto => 'hysteria2', endpoint => "$srv:$prt", outbound => \%ob };
    }
    if ($t eq 'socks5' || $t eq 'http') {
        my %ob = (type => ($t eq 'socks5' ? 'socks' : 'http'), tag => 'upstream-proxy', server => $srv, server_port => $prt);
        $ob{version}  = '5' if $t eq 'socks5';
        $ob{username} = $kv->{username} if $kv->{username};
        $ob{password} = $kv->{password} if $kv->{password};
        attach_resolver(\%ob);
        return { name => $name, proto => $ob{type}, endpoint => "$srv:$prt", outbound => \%ob };
    }
    return undef;
}

sub parse_subscription_text {
    my ($txt) = @_;
    $txt =~ s/^\x{FEFF}//;
    $txt =~ s/\r\n/\n/g;
    my @nodes;

    # 1) 尝试 sing-box JSON（含 outbounds 数组）
    if ($txt =~ /^\s*\{/) {
        my $j = eval { decode_json($txt) };
        if (ref($j) eq 'HASH' && ref($j->{outbounds}) eq 'ARRAY') {
            for my $o (@{ $j->{outbounds} }) {
                next unless ref($o) eq 'HASH';
                my $t = lc($o->{type} // '');
                next if !$t || $t =~ /^(direct|block|dns|selector|urltest)$/;
                next unless $o->{server};
                my %copy = %$o;
                my $orig_tag = $copy{tag} // "$copy{server}:" . ($copy{server_port} // '');
                $copy{tag} = 'upstream-proxy';
                delete $copy{detour};
                attach_resolver(\%copy);
                push @nodes, {
                    name     => $orig_tag,
                    proto    => $t,
                    endpoint => "$copy{server}:" . ($copy{server_port} // 'multi'),
                    outbound => \%copy,
                };
            }
            return \@nodes if @nodes;
        }
    }

    # 2) 若整段是 Base64（不含 :// 且无 proxies:），先解码
    if ($txt !~ m{://} && $txt !~ /^\s*proxies\s*:/m) {
        my $dec = b64_decode_any($txt);
        if (length($dec) && ($dec =~ m{://} || $dec =~ /proxies\s*:/)) {
            utf8::decode($dec);
            $txt = $dec;
            $txt =~ s/\r\n/\n/g;
        }
    }

    # 3) 逐行扫描 URI 分享链接与 Clash 行内/块状节点
    my @lines = split /\n/, $txt;
    my $in_proxies = 0;
    my (%cur_kv, %cur_nested, $cur_sub);
    my $flush_block = sub {
        if (%cur_kv) {
            my $n = clash_hash_to_node(\%cur_kv, \%cur_nested);
            push @nodes, $n if $n;
        }
        %cur_kv = (); %cur_nested = (); $cur_sub = '';
    };

    for my $raw_line (@lines) {
        my $trimmed = $raw_line;
        $trimmed =~ s/^\s+|\s+$//g;
        next unless length $trimmed;
        next if $trimmed =~ /^#/;

        if ($trimmed =~ m{^(?:vless|vmess|trojan|ss|hysteria2|hy2|tuic|socks5|socks5h|socks|http|https)://}i) {
            my $n = parse_uri($trimmed);
            push @nodes, $n if $n;
            next;
        }
        if ($raw_line =~ /^proxies\s*:/) {
            $in_proxies = 1;
            next;
        }
        if ($in_proxies) {
            if ($raw_line =~ /^[A-Za-z0-9_-]+\s*:/) {
                $flush_block->();
                $in_proxies = 0;
                next;
            }
            if ($trimmed =~ /^-\s*\{(.*)\}\s*$/) {
                $flush_block->();
                my $n = parse_clash_flow_map($1);
                push @nodes, $n if $n;
                next;
            }
            if ($raw_line =~ /^\s*-\s+([a-zA-Z0-9_-]+)\s*:\s*(.*?)\s*$/) {
                $flush_block->();
                my ($k, $v) = ($1, $2);
                $v =~ s/^['"]|['"]$//g;
                $cur_kv{$k} = $v;
                next;
            }
            if (%cur_kv) {
                if ($raw_line =~ /^\s{4,}([a-zA-Z0-9_-]+-opts|headers)\s*:\s*$/) {
                    $cur_sub = ($1 eq 'headers') ? 'ws-opts' : $1;
                    $cur_nested{$cur_sub} //= {};
                } elsif ($cur_sub && $raw_line =~ /^\s{6,}([a-zA-Z0-9_-]+)\s*:\s*(.*?)\s*$/) {
                    my ($k, $v) = ($1, $2);
                    $v =~ s/^['"]|['"]$//g;
                    $cur_nested{$cur_sub}{$k} = $v;
                } elsif ($raw_line =~ /^\s{2,4}([a-zA-Z0-9_-]+)\s*:\s*(.*?)\s*$/) {
                    $cur_sub = '';
                    my ($k, $v) = ($1, $2);
                    $v =~ s/^['"]|['"]$//g;
                    $cur_kv{$k} = $v;
                }
            }
        }
    }
    $flush_block->();
    return \@nodes;
}

sub build_full_config {
    my ($outbound, $mixed_port) = @_;
    my @inbounds;
    if ($mixed_port > 0) {
        push @inbounds, {
            type        => 'mixed',
            tag         => 'mixed-in',
            listen      => '0.0.0.0',
            listen_port => int($mixed_port),
        };
    } else {
        push @inbounds, {
            type                  => 'tun',
            tag                   => 'tun-in',
            interface_name        => 'tun0',
            address               => [ '10.253.253.1/30' ],
            auto_route            => JSON::PP::true,
            strict_route          => JSON::PP::true,
            stack                 => 'gvisor',
            route_exclude_address => [ '127.0.0.0/8', '172.16.0.0/12', '192.168.65.0/24' ],
        };
    }

    my %cfg = (
        log => { level => 'warn', timestamp => JSON::PP::true },
        dns => {
            servers => [
                { tag => 'remote',    type => 'https', server => '1.1.1.1', detour => 'upstream-proxy' },
                { tag => 'hosts-dns', type => 'hosts' },
                { tag => 'bootstrap', type => 'https', server => '223.5.5.5' },
            ],
            rules      => [ { domain => [ 'host.docker.internal' ], server => 'hosts-dns' } ],
            final      => 'remote',
            strategy   => 'ipv4_only',
            optimistic => { enabled => JSON::PP::true, timeout => '1h' },
        },
        inbounds  => \@inbounds,
        outbounds => [ $outbound ],
        route     => {
            auto_detect_interface   => JSON::PP::true,
            default_mark            => 666,
            default_domain_resolver => 'bootstrap',
            rules                   => [
                { action => 'sniff' },
                { protocol => 'dns', action => 'hijack-dns' },
            ],
            final => 'upstream-proxy',
        },
    );
    return \%cfg;
}

my $chosen;

if ($mode eq 'port') {
    my $s = $port_spec;
    $s =~ s/^\s+|\s+$//g;
    $s =~ s{^[A-Za-z0-9+.-]+://}{};
    $s =~ s{/$}{};
    my ($host, $port);
    if ($s =~ /^(\d{1,5})$/) {
        $host = 'host.docker.internal'; $port = int($1);
    } elsif ($s =~ /^([A-Za-z0-9.-]+):(\d{1,5})$/) {
        $host = $1; $port = int($2);
        $host = 'host.docker.internal' if $host eq '127.0.0.1' || $host eq 'localhost';
    } else {
        die "端口格式无效：$port_spec\n";
    }
    die "端口超出范围：$port\n" if $port < 1 || $port > 65535;
    my %ob = (
        type        => 'socks',
        tag         => 'upstream-proxy',
        server      => $host,
        server_port => $port,
        version     => '5',
    );
    attach_resolver(\%ob);
    $chosen = { name => "$host:$port", proto => 'socks5', endpoint => "$host:$port", outbound => \%ob };
} else {
    my @nodes;
    if (length $sub_file) {
        open my $fh, '<:raw', $sub_file or die "无法读取订阅文件 $sub_file: $!\n";
        local $/; my $raw = <$fh>; close $fh;
        utf8::decode($raw);
        @nodes = @{ parse_subscription_text($raw) };
    } elsif (length $uri_arg) {
        @nodes = @{ parse_subscription_text($uri_arg) };
    } else {
        die "请提供 --uri 或 --sub-file\n";
    }

    die "未能从输入链接或订阅中解析出任何有效节点（支持 vless / hy2 / hysteria2 / trojan / vmess / ss / tuic / socks5 / Base64 订阅 / Clash YAML / sing-box JSON）\n"
        unless @nodes;

    if ($list_only) {
        for (my $i = 0; $i < @nodes; $i++) {
            my $n = $nodes[$i];
            my $nm = $n->{name} // '';
            $nm =~ s/[\t\r\n]+/ /g;
            print(($i + 1) . "\t$n->{proto}\t$n->{endpoint}\t$nm\n");
        }
        exit 0;
    }

    if (defined $select && length $select) {
        if ($select =~ /^\d+$/ && int($select) >= 1 && int($select) <= scalar(@nodes)) {
            $chosen = $nodes[int($select) - 1];
        } else {
            my $kw = lc($select);
            for my $n (@nodes) {
                if (index(lc($n->{name} // ''), $kw) >= 0 || index(lc($n->{endpoint} // ''), $kw) >= 0) {
                    $chosen = $n; last;
                }
            }
            die "在订阅中未找到匹配「$select」的节点\n" unless $chosen;
        }
    } else {
        $chosen = $nodes[0];
    }
}

my $cfg = build_full_config($chosen->{outbound}, $mixed_only);
my $json_out = JSON::PP->new->utf8->pretty->canonical->encode($cfg);

if (length $out_file) {
    open my $fh, '>:raw', $out_file or die "无法写入 $out_file: $!\n";
    print $fh $json_out;
    close $fh;
    my $nm = $chosen->{name} // '';
    $nm =~ s/[\t\r\n]+/ /g;
    print "$chosen->{proto}\t$chosen->{endpoint}\t$nm\n";
} else {
    print $json_out;
}
