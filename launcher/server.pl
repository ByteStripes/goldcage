#!/usr/bin/perl
# GoldCage 启动器本地后台管理服务（macOS 原生 Perl 标准库实现，零第三方依赖）
# 仅监听 127.0.0.1，通过随机启动 Token + 无 CORS 头防御外部网页跨站请求（CSRF）。
# 全链路严格处理 UTF-8 文件系统路径（完美兼容含中文路径如「桌面」「作者版」等目录）。
use strict;
use warnings;
use utf8;
use IO::Socket::INET;
use JSON::PP qw(encode_json decode_json);
use POSIX qw(:sys_wait_h strftime);
use Cwd qw(abs_path);
use File::Basename qw(dirname);

binmode(STDOUT, ':utf8');
binmode(STDERR, ':utf8');

$ENV{PATH} = "/usr/local/bin:/opt/homebrew/bin:/Applications/Docker.app/Contents/Resources/bin:/usr/bin:/bin:/usr/sbin:/sbin:" . ($ENV{PATH} // '');

# 操作系统边界 UTF-8 编解码辅助函数：内部一律使用解码后的 Unicode 字符，进出内核/Shell 一律转为 UTF-8 字节流
sub fs_bytes {
    my ($s) = @_;
    return '' unless defined $s;
    my $b = "$s";
    utf8::encode($b) if utf8::is_utf8($b);
    return $b;
}

sub dec_utf8 {
    my ($s) = @_;
    return '' unless defined $s;
    my $c = "$s";
    utf8::decode($c) unless utf8::is_utf8($c);
    return $c;
}

sub f_exists { return -f fs_bytes($_[0]); }
sub d_exists { return -d fs_bytes($_[0]); }
sub w_exists { return -w fs_bytes($_[0]); }

my $ROOT_RAW = abs_path(dirname(abs_path($0)) . '/..');
chdir($ROOT_RAW) or die "无法进入项目目录 $ROOT_RAW: $!\n";
my $ROOT = dec_utf8($ROOT_RAW);

my $REQ_PORT   = int($ENV{LAUNCHER_PORT} // 3399);
my $STATE_FILE = "$ROOT/.launcher-state";
my $TOKEN_FILE = "$ROOT/.launcher-token";
my $TASK_DIR   = "$ROOT/.launcher-tasks";
mkdir(fs_bytes($TASK_DIR), 0700) unless d_exists($TASK_DIR);

# 持久化本机专属防跨站 Token（权限 0600 仅当前系统用户可读；服务重启后已打开的窗口仍无缝有效，不再报 Invalid launcher token）
my @HEX = ('0'..'9', 'a'..'f');
my $BOOT_TOKEN = '';
if (f_exists($TOKEN_FILE)) {
    if (open(my $tfh, '<:raw', fs_bytes($TOKEN_FILE))) {
        my $saved = <$tfh> // '';
        close($tfh);
        $saved =~ s/\s+//g;
        $BOOT_TOKEN = $saved if $saved =~ /^[0-9a-f]{32}$/;
    }
}
if (!$BOOT_TOKEN) {
    $BOOT_TOKEN = join('', map { $HEX[int(rand(16))] } 1..32);
    if (open(my $tfh, '>:raw', fs_bytes($TOKEN_FILE))) {
        chmod(0600, fs_bytes($TOKEN_FILE));
        print $tfh "$BOOT_TOKEN\n";
        close($tfh);
    }
}

$SIG{PIPE} = 'IGNORE';

my $server;
my $PORT = $REQ_PORT;
for (my $try = 0; $try < 40; $try++) {
    $server = IO::Socket::INET->new(
        LocalAddr => '127.0.0.1',
        LocalPort => $PORT,
        Proto     => 'tcp',
        Listen    => 32,
        ReuseAddr => 1,
    );
    last if $server;
    $PORT++;
}
die "无法在 127.0.0.1 绑定启动器端口\n" unless $server;

if (open(my $sf, '>:raw', fs_bytes($STATE_FILE))) {
    chmod(0600, fs_bytes($STATE_FILE));
    print $sf "$$:$PORT\n";
    close($sf);
}

END {
    if (defined($STATE_FILE) && f_exists($STATE_FILE)) {
        if (open(my $fh, '<:raw', fs_bytes($STATE_FILE))) {
            my $line = <$fh> // '';
            close($fh);
            unlink(fs_bytes($STATE_FILE)) if $line =~ /^$$:/;
        }
    }
}

print "GoldCage Launcher listening on http://127.0.0.1:$PORT\n";

sub read_file_utf8 {
    my ($p) = @_;
    open(my $fh, '<:raw', fs_bytes($p)) or return '';
    local $/; my $s = <$fh>; close($fh);
    return dec_utf8($s);
}

sub read_env_map {
    my ($p) = @_;
    my %m;
    return \%m unless f_exists($p);
    for my $line (split /\r?\n/, read_file_utf8($p)) {
        next if $line =~ /^\s*#/ || $line !~ /^([A-Za-z0-9_]+)=(.*)$/;
        $m{$1} = $2;
    }
    return \%m;
}

sub write_env_key {
    my ($p, $key, $val) = @_;
    $val //= '';
    $val =~ s/[\r\n]+/ /g;
    my @lines = f_exists($p) ? split(/\r?\n/, read_file_utf8($p), -1) : ();
    pop @lines if @lines && $lines[-1] eq '';
    my $done = 0;
    for my $ln (@lines) {
        if (!$done && $ln =~ /^#?\Q$key\E=/) {
            $ln = "$key=$val";
            $done = 1;
        }
    }
    push @lines, "$key=$val" unless $done;
    my $content = join("\n", @lines) . "\n";
    open(my $fh, '>:raw', fs_bytes($p)) or return 0;
    print $fh fs_bytes($content);
    close($fh);
    return 1;
}

sub mask_node_url {
    my ($u) = @_;
    return '' unless defined $u && length $u;
    if ($u =~ m{^([a-zA-Z0-9+.-]+://)([^@#\?]+)\@(.+)$}) {
        return "${1}***\@$3";
    }
    if ($u =~ m{^(vmess://)(.{10}).+$}i) {
        return "${1}${2}...";
    }
    if ($u =~ m{^(https?://[^/\?]+)(/.*)$}i) {
        return "${1}/***";
    }
    return $u;
}

sub shell_quote {
    my ($s) = @_;
    $s //= '';
    $s =~ s/'/'\\''/g;
    return "'$s'";
}

sub run_bash_capture {
    my ($script) = @_;
    my $cmd = fs_bytes("/bin/bash -c " . shell_quote($script) . " 2>&1");
    my $out = `$cmd`;
    my $rc  = ($? == -1) ? 1 : ($? >> 8);
    return ($rc, dec_utf8($out));
}

sub start_async_task {
    my ($bash_body) = @_;
    my $tid = sprintf("t_%d_%04d", time(), int(rand(10000)));
    my $log_file  = "$TASK_DIR/$tid.log";
    my $code_file = "$TASK_DIR/$tid.exit";
    if (open(my $lf, '>:raw', fs_bytes($log_file))) { close($lf); }

    my $pid = fork();
    if (defined($pid) && $pid == 0) {
        my $grand = fork();
        if (defined($grand) && $grand == 0) {
            close($server);
            open(STDIN,  '<', '/dev/null');
            open(STDOUT, '>>:raw', fs_bytes($log_file));
            open(STDERR, '>&STDOUT');
            chdir(fs_bytes($ROOT));
            my $rc = system('/bin/bash', '-c', fs_bytes($bash_body));
            my $exit_code = ($rc == -1) ? 1 : ($rc >> 8);
            if (open(my $cf, '>:raw', fs_bytes($code_file))) {
                print $cf "$exit_code\n";
                close($cf);
            }
            POSIX::_exit(0);
        }
        POSIX::_exit(0);
    }
    waitpid($pid, 0) if defined $pid;
    return $tid;
}

sub get_project_prefix {
    my $compose = read_file_utf8("$ROOT/compose.yaml");
    if ($compose =~ /^name:\s*([A-Za-z0-9_-]+)/m) {
        return $1;
    }
    return 'goldcage';
}

sub is_port_open {
    my ($prt) = @_;
    my $s = IO::Socket::INET->new(
        PeerAddr => '127.0.0.1',
        PeerPort => int($prt),
        Proto    => 'tcp',
        Timeout  => 0.35,
    );
    if ($s) { close($s); return 1; }
    return 0;
}

sub parse_singbox_summary {
    my ($sb_path) = @_;
    return ('', '', '') unless f_exists($sb_path);
    my $raw = read_file_utf8($sb_path);
    my $j = eval { decode_json(fs_bytes($raw)) };
    return ('', '', '') unless ref($j) eq 'HASH' && ref($j->{outbounds}) eq 'ARRAY' && @{ $j->{outbounds} };
    my $ob = $j->{outbounds}[0];
    my $proto = $ob->{type} // '';
    my $srv   = $ob->{server} // '';
    my $prt   = $ob->{server_port} // (ref($ob->{server_ports}) eq 'ARRAY' ? join(',', @{ $ob->{server_ports} }) : '');
    my $ep    = ($srv eq 'host.docker.internal') ? "127.0.0.1:$prt" : ($srv ? "$srv:$prt" : '');
    return ($proto, $ep, $ob->{tag} // '');
}

my %ENV_REGISTRY;

sub probe_live_container_meta {
    my ($cid) = @_;
    return ('', '', '', '', '', '') unless $cid;
    my $sh = q~
v=""; p=""; ip=""; cc=""; city=""; tz=""; lang=""
if [ -r /config/.identity ]; then
  v=$(grep -E '^VENDOR=' /config/.identity | head -n1 | cut -d= -f2- | sed 's/\\ / /g' | tr -d '"')
  p=$(grep -E '^PRODUCT=' /config/.identity | head -n1 | cut -d= -f2- | sed 's/\\ / /g' | tr -d '"')
fi
if [ -r /config/.region ]; then
  if [ -f /config/.region ] && [ ! -L /config/.region ]; then while IFS== read -r k v0; do v0=$(printf "%s" "$v0" | tr -d "\042\r|"); case "$k" in SAVED_COUNTRY) SAVED_COUNTRY="$v0";; SAVED_IP) SAVED_IP="$v0";; SAVED_CITY) SAVED_CITY="$v0";; SAVED_TZ) SAVED_TZ="$v0";; SAVED_LANG) SAVED_LANG="$v0";; esac; done < /config/.region; fi
  ip="$SAVED_IP"; cc="$SAVED_COUNTRY"; city="$SAVED_CITY"; tz="$SAVED_TZ"; lang="$SAVED_LANG"
fi
[ -z "$tz" ] && [ -r /etc/timezone ] && tz=$(cat /etc/timezone)
printf "%s|%s|%s|%s|%s|%s\n" "${v}${p:+ $p}" "$ip" "$cc" "$city" "$tz" "$lang"
~;
    my ($rc, $out) = run_bash_capture("docker exec " . shell_quote($cid) . " sh -c " . shell_quote($sh) . " 2>/dev/null");
    $out =~ s/\r?\n$//;
    my ($hw, $ip, $cc, $city, $tz, $lang) = split /\|/, ($out // ''), 6;
    $hw =~ s/\\ / /g if defined $hw;
    return ($hw // '', $ip // '', $cc // '', $city // '', $tz // '', $lang // '');
}

sub discover_docker_projects {
    my %projs;
    my ($rc, $out) = run_bash_capture(q{docker ps -a --format '{{.ID}}|{{.Names}}|{{.State}}|{{.Label "com.docker.compose.project"}}|{{.Label "com.docker.compose.service"}}|{{.Label "com.docker.compose.project.working_dir"}}'});
    return \%projs unless $rc == 0 && length $out;

    for my $ln (split /\r?\n/, $out) {
        my ($cid, $cname, $cstate, $proj, $svc, $wdir) = split /\|/, $ln, 6;
        next if defined $proj && lc($proj) eq 'goldcage-guest';
        next unless $proj && $proj =~ /^(?:goldcage|claudebox)(?:-[A-Za-z0-9_-]+)?$/;
        next unless $svc && ($svc eq 'desktop' || $svc eq 'net');
        $projs{$proj} //= { project => $proj, workdir => ($wdir // ''), running => 0 };
        $projs{$proj}{workdir} ||= $wdir if $wdir;
        if ($svc eq 'desktop') {
            $projs{$proj}{desktop_cid} = $cid;
            $projs{$proj}{running} = 1 if ($cstate // '') eq 'running';
        } elsif ($svc eq 'net') {
            $projs{$proj}{net_cid} = $cid;
        }
    }

    for my $p (keys %projs) {
        my $info = $projs{$p};
        if ($info->{net_cid}) {
            my ($nrc, $nout) = run_bash_capture("docker inspect " . shell_quote($info->{net_cid}));
            my $arr = eval { decode_json(fs_bytes($nout)) };
            if (ref($arr) eq 'ARRAY' && @$arr) {
                my $ins = $arr->[0];
                $info->{hostname} = $ins->{Config}{Hostname} // '';
                my $ports = $ins->{NetworkSettings}{Ports}{'3000/tcp'};
                if (ref($ports) eq 'ARRAY' && @$ports && $ports->[0]{HostPort}) {
                    $info->{host_port} = int($ports->[0]{HostPort});
                }
                for my $m (@{ $ins->{Mounts} // [] }) {
                    if (($m->{Destination} // '') eq '/etc/sing-box/config.json' && $m->{Source}) {
                        $info->{singbox_path} = $m->{Source};
                    }
                }
            }
        }
        if ($info->{desktop_cid}) {
            my ($drc, $dout) = run_bash_capture("docker inspect " . shell_quote($info->{desktop_cid}));
            my $arr = eval { decode_json(fs_bytes($dout)) };
            if (ref($arr) eq 'ARRAY' && @$arr) {
                my $ins = $arr->[0];
                for my $m (@{ $ins->{Mounts} // [] }) {
                    if (($m->{Destination} // '') eq '/config') {
                        $info->{data_volume} = $m->{Name} || $m->{Source} || '';
                    }
                }
                my %cenv;
                for my $e (@{ $ins->{Config}{Env} // [] }) {
                    if ($e =~ /^([A-Za-z0-9_]+)=(.*)$/) { $cenv{$1} = $2; }
                }
                $info->{cenv} = \%cenv;
            }
            if ($info->{running}) {
                my ($hw, $ip, $cc, $city, $tz, $lang) = probe_live_container_meta($info->{desktop_cid});
                $info->{hw} = $hw; $info->{live_ip} = $ip; $info->{live_cc} = $cc;
                $info->{live_city} = $city; $info->{live_tz} = $tz; $info->{live_lang} = $lang;
            }
        }
    }
    return \%projs;
}

sub build_instance_record {
    my ($id, $nm, $proj, $wdir, $ef, $def_port_fallback, $docker_running, $dinfo, $is_ext, $disc_label) = @_;
    my $env = f_exists($ef) ? read_env_map($ef) : {};
    my $cenv = ($dinfo && $dinfo->{cenv}) ? $dinfo->{cenv} : {};

    my $prt = int($env->{DESKTOP_PORT} || ($dinfo && $dinfo->{host_port}) || $def_port_fallback);
    my $running = 0;
    if ($docker_running) {
        $running = ($dinfo && $dinfo->{running}) ? 1 : (is_port_open($prt) ? 1 : 0);
    }

    my $sb_abs = '';
    if ($env->{SINGBOX_CONFIG}) {
        my $rel = $env->{SINGBOX_CONFIG}; $rel =~ s{^\./}{};
        $sb_abs = ($rel =~ m{^/}) ? $rel : "$wdir/$rel";
    } elsif ($dinfo && $dinfo->{singbox_path}) {
        $sb_abs = $dinfo->{singbox_path};
    } else {
        $sb_abs = ($nm eq 'default' || $is_ext) ? "$wdir/proxy/sing-box.json" : "$wdir/instances/$nm/sing-box.json";
    }
    my ($ob_proto, $ob_ep) = parse_singbox_summary($sb_abs);

    my $pmode = $env->{PROXY_MODE} || '';
    if (!$pmode) {
        if ($env->{PROXY_NODE_URL}) { $pmode = 'node'; }
        elsif ($ob_proto && $ob_proto ne 'socks') { $pmode = 'node'; }
        else { $pmode = 'port'; }
    }
    my $pport = $env->{PROXY_PORT} || '';
    if (!$pport && $ob_proto eq 'socks' && $ob_ep =~ /:(\d+)$/) { $pport = $1; }
    $pport ||= ($proj =~ /^goldcage-author/ ? '3066' : '7890');

    my $node_url = $env->{PROXY_NODE_URL} // '';
    my $node_label = '';
    if ($node_url =~ /#(.+)$/) {
        $node_label = $1;
        $node_label =~ tr/+/ /;
        $node_label =~ s/%([0-9A-Fa-f]{2})/chr(hex($1))/eg;
        $node_label = dec_utf8($node_label);
    }

    my $locked_ip = $env->{BOX_LOCKED_IP} || ($dinfo && $dinfo->{live_ip}) || $cenv->{BOX_LOCKED_IP} || '';
    my $country   = $env->{BOX_COUNTRY}   || ($dinfo && $dinfo->{live_cc}) || $cenv->{BOX_COUNTRY}   || 'auto';
    $country = ($dinfo->{live_cc}) if ($country eq 'auto' && $dinfo && $dinfo->{live_cc});
    my $city      = $env->{BOX_CITY}      || ($dinfo && $dinfo->{live_city}) || $cenv->{BOX_CITY}    || '';
    my $tz        = $env->{BOX_TZ}        || ($dinfo && $dinfo->{live_tz})   || $cenv->{BOX_TZ}      || 'auto';
    $tz = ($dinfo->{live_tz}) if ($tz eq 'auto' && $dinfo && $dinfo->{live_tz});
    if (!$city && $tz && $tz ne 'auto' && $tz =~ m{/([^/]+)$}) {
        $city = $1;
        $city =~ tr/_/ /;
    }
    my $lang      = $env->{BOX_LANG}      || ($dinfo && $dinfo->{live_lang}) || $cenv->{BOX_LANG}    || 'auto';
    $lang = ($dinfo->{live_lang}) if ($lang eq 'auto' && $dinfo && $dinfo->{live_lang});
    my $hostname  = $env->{BOX_HOSTNAME}  || ($dinfo && $dinfo->{hostname})  || '';
    my $vol       = $env->{DATA_VOLUME}   || ($dinfo && $dinfo->{data_volume}) || ($nm eq 'default' ? 'desktop_config' : "desktop-${nm}_config");
    my $hw        = ($dinfo && $dinfo->{hw}) ? $dinfo->{hw} : '';
    my $disp_name = (defined($env->{BOX_DISPLAY_NAME}) && length($env->{BOX_DISPLAY_NAME})) ? $env->{BOX_DISPLAY_NAME} : $nm;

    my $inst_arg = $nm;
    if ($is_ext && $ef =~ m{/instances/([^/]+)/\.env$}) { $inst_arg = $1; }
    elsif ($is_ext) { $inst_arg = 'default'; }

    $ENV_REGISTRY{$id} = {
        id           => $id,
        name         => $nm,
        display_name => $disp_name,
        inst_arg     => $inst_arg,
        project      => $proj,
        workdir      => $wdir,
        env_file     => $ef,
        sb_path      => $sb_abs,
        desktop_port => $prt,
        is_ext       => $is_ext,
    };

    return {
        id                    => $id,
        name                  => $nm,
        display_name          => $disp_name,
        note                  => ($env->{BOX_NOTE} // ''),
        project               => $proj,
        is_external           => ($is_ext ? JSON::PP::true : JSON::PP::false),
        discovered_label      => ($disc_label // ''),
        status                => ($running ? 'running' : 'stopped'),
        desktop_port          => $prt,
        url                   => "http://127.0.0.1:$prt",
        proxy_mode            => $pmode,
        proxy_port            => $pport,
        proxy_node_url        => $node_url,
        proxy_node_url_masked => mask_node_url($node_url),
        proxy_sub_node        => ($env->{PROXY_SUB_NODE} // ''),
        outlet_proto          => ($ob_proto || ($pmode eq 'port' ? 'socks5' : 'node')),
        outlet_endpoint       => $ob_ep,
        outlet_label          => $node_label,
        locked_ip             => $locked_ip,
        country               => $country,
        city                  => $city,
        timezone              => $tz,
        lang                  => $lang,
        hostname              => $hostname,
        hardware_model        => $hw,
        data_volume           => $vol,
        hostrun_enabled       => (($env->{HOSTRUN_ENABLED} // '1') ne '0' ? JSON::PP::true : JSON::PP::false),
        scale                 => ($env->{BOX_SCALE} || '2'),
    };
}

sub build_state {
    my $prefix = get_project_prefix();
    my ($author_rc) = run_bash_capture("cd " . shell_quote($ROOT) . " && . mac/lib-instance.sh && is_author");
    my $is_author = ($author_rc == 0) ? JSON::PP::true : JSON::PP::false;

    if (!f_exists("$ROOT/.env") && f_exists("$ROOT/.env.example")) {
        run_bash_capture("cd " . shell_quote($ROOT) . " && cp .env.example .env && chmod 600 .env");
    }

    my ($d_rc, $d_out) = run_bash_capture("docker info --format '{{.NCPU}}|{{.MemTotal}}' 2>/dev/null");
    my $docker_running = ($d_rc == 0 && $d_out =~ /^\d+\|\d+/) ? 1 : 0;
    my ($ncpu, $mem_gb) = (0, 0);
    if ($docker_running && $d_out =~ /^(\d+)\|(\d+)/) {
        $ncpu = int($1);
        $mem_gb = int(($2 + 536870912) / 1073741824);
    }

    my $def_env = read_env_map("$ROOT/.env");
    my $def_img = $def_env->{DESKTOP_IMAGE} || ($prefix eq 'goldcage-author' ? 'goldcage-author-desktop:local' : 'goldcage-desktop:latest');
    my $image_ready = 0;
    if ($docker_running) {
        my ($irc) = run_bash_capture("docker image inspect " . shell_quote($def_img) . " >/dev/null 2>&1 || docker image inspect goldcage-author-desktop:local >/dev/null 2>&1 || docker image inspect goldcage-desktop:latest >/dev/null 2>&1");
        $image_ready = ($irc == 0) ? 1 : 0;
    }

    my $discovered = $docker_running ? discover_docker_projects() : {};
    %ENV_REGISTRY = ();
    my %seen_projects;
    my %used_volumes;

    my @local_names = ('default');
    if (opendir(my $dh, fs_bytes("$ROOT/instances"))) {
        for my $raw_d (sort readdir($dh)) {
            my $d = dec_utf8($raw_d);
            next if lc($d) eq 'guest';
            next if $d =~ /^\./;
            push @local_names, $d if f_exists("$ROOT/instances/$d/.env");
        }
        closedir($dh);
    }

    my @instances;
    my ($run_cnt, $stop_cnt) = (0, 0);
    my $def_port_fallback = ($prefix eq 'goldcage-author') ? 3317 : 3000;

    for my $nm (@local_names) {
        my $proj = ($nm eq 'default') ? $prefix : "$prefix-$nm";
        my $dinfo = $discovered->{$proj} || ($nm eq 'default' ? $discovered->{claudebox} : undef);
        $seen_projects{$proj} = 1;
        $seen_projects{claudebox} = 1 if $nm eq 'default' && $discovered->{claudebox};

        my $ef = ($nm eq 'default') ? "$ROOT/.env" : "$ROOT/instances/$nm/.env";
        my $other_real = scalar(grep { !$seen_projects{$_} } keys %$discovered);
        if ($nm eq 'default' && !f_exists("$ROOT/proxy/sing-box.json") && !$dinfo && $other_real > 0) {
            next;
        }

        my $disc_lbl = $dinfo ? '已匹配本机既有环境' : '';
        my $rec = build_instance_record($nm, $nm, ($dinfo ? $dinfo->{project} : $proj), $ROOT, $ef, $def_port_fallback, $docker_running, $dinfo, 0, $disc_lbl);
        if (($rec->{data_volume} // '') eq 'goldcage_guest_profile' || ($rec->{desktop_port} // '') eq '13001') {
            delete $ENV_REGISTRY{$rec->{id}};
            next;
        }
        $used_volumes{$rec->{data_volume}} = 1 if $rec->{data_volume};
        push @instances, $rec;
    }

    for my $proj (sort keys %$discovered) {
        next if $seen_projects{$proj};
        my $dinfo = $discovered->{$proj};
        my $wdir = $dinfo->{workdir} || $ROOT;
        my $ef = "$wdir/.env";
        my $disp = $proj;
        if ($proj =~ /^(?:goldcage-author|goldcage|claudebox)-(.+)$/) {
            my $sub = $1;
            if (f_exists("$wdir/instances/$sub/.env")) {
                $ef = "$wdir/instances/$sub/.env";
            }
        }
        my $id = "ext:$proj";
        my $rec = build_instance_record($id, $disp, $proj, $wdir, $ef, ($proj =~ /^goldcage-author/ ? 3317 : 3000), $docker_running, $dinfo, 1, '已自动发现既有安装环境');
        if (($rec->{data_volume} // '') eq 'goldcage_guest_profile' || ($rec->{desktop_port} // '') eq '13001') {
            delete $ENV_REGISTRY{$rec->{id}};
            next;
        }
        $used_volumes{$rec->{data_volume}} = 1 if $rec->{data_volume};
        unshift @instances, $rec if $rec->{status} eq 'running';
        push @instances, $rec    if $rec->{status} ne 'running';
    }

    for my $it (@instances) {
        if ($it->{status} eq 'running') { $run_cnt++; } else { $stop_cnt++; }
    }

    my @orphan_vols;
    if ($docker_running) {
        my ($vrc, $vout) = run_bash_capture("docker volume ls --format '{{.Name}}' 2>/dev/null");
        if ($vrc == 0) {
            for my $v (split /\r?\n/, $vout) {
                $v =~ s/^\s+|\s+$//g;
                next unless $v =~ /^(?:claudebox-home|desktop_config|goldcage-author-home|desktop-[A-Za-z0-9_-]+_config|goldcage-author-[A-Za-z0-9_-]+_config)$/;
                next if $used_volumes{$v};
                push @orphan_vols, $v;
            }
        }
    }

    return {
        ok             => JSON::PP::true,
        os             => 'mac',
        project_prefix => $prefix,
        author_mode    => $is_author,
        docker         => {
            running     => ($docker_running ? JSON::PP::true : JSON::PP::false),
            ncpu        => $ncpu,
            mem_gb      => $mem_gb,
            image_ready => ($image_ready ? JSON::PP::true : JSON::PP::false),
        },
        summary        => {
            total   => scalar(@instances),
            running => $run_cnt,
            stopped => $stop_cnt,
        },
        orphan_volumes => \@orphan_vols,
        instances      => \@instances,
    };
}

sub resolve_target_env {
    my ($key) = @_;
    return undef if lc($key) eq 'guest' || lc($key) eq 'all';
    build_state() unless %ENV_REGISTRY;
    if (exists $ENV_REGISTRY{$key}) {
        return $ENV_REGISTRY{$key};
    }
    return undef unless $key =~ /^[a-zA-Z0-9][a-zA-Z0-9_-]*$/;
    my $prefix = get_project_prefix();
    my $ef = $key eq 'default' ? "$ROOT/.env" : "$ROOT/instances/$key/.env";
    my $cfg = f_exists($ef) ? read_env_map($ef) : {};
    return undef if ($cfg->{DATA_VOLUME} // '') eq 'goldcage_guest_profile' || ($cfg->{DESKTOP_PORT} // '') eq '13001';
    return {
        id           => $key,
        name         => $key,
        display_name => $key,
        inst_arg     => $key,
        project      => ($key eq 'default' ? $prefix : "$prefix-$key"),
        workdir      => $ROOT,
        env_file     => ($key eq 'default' ? "$ROOT/.env" : "$ROOT/instances/$key/.env"),
        desktop_port => ($prefix eq 'goldcage-author' ? 3317 : 3000),
        is_ext       => 0,
    };
}

sub generate_unique_slug {
    my ($input) = @_;
    $input //= '';
    $input =~ s/^\s+|\s+$//g;
    if ($input =~ /^[a-z0-9][a-z0-9-]*$/ && $input ne 'default' && $input ne 'all' && $input ne 'guest' && !d_exists("$ROOT/instances/$input")) {
        return $input;
    }
    my $idx = 2;
    while (d_exists("$ROOT/instances/env-$idx")) { $idx++; }
    return "env-$idx";
}

sub handle_rename {
    my ($body) = @_;
    my $t    = resolve_target_env($body->{instance} // 'default');
    return { ok => JSON::PP::false, error => '无效或保留的实例' } unless $t;
    my $disp = $body->{display_name} // '';
    my $note = $body->{note};
    $disp =~ s/^\s+|\s+$//g;
    $disp =~ s/[\r\n]+/ /g;
    return { ok => JSON::PP::false, error => '环境显示名称不能为空' } unless length $disp;

    my $ef = $t->{env_file};
    if (!f_exists($ef) && $t->{inst_arg} eq 'default' && f_exists("$t->{workdir}/.env.example")) {
        run_bash_capture("cd " . shell_quote($t->{workdir}) . " && cp .env.example .env && chmod 600 .env");
    }
    return { ok => JSON::PP::false, error => "找不到该环境的配置文件：$ef" } unless f_exists($ef);

    write_env_key($ef, 'BOX_DISPLAY_NAME', $disp) or return { ok => JSON::PP::false, error => '写入名称失败' };
    if (defined $note) {
        $note =~ s/[\r\n]+/ /g;
        write_env_key($ef, 'BOX_NOTE', $note);
    }
    return { ok => JSON::PP::true, display_name => $disp };
}

sub handle_parse_sub {
    my ($body) = @_;
    my $url = $body->{url} // '';
    return { ok => JSON::PP::false, error => '订阅链接不能为空' } unless length $url;
    my $script = "set -e; cd " . shell_quote($ROOT) . "; . mac/lib-instance.sh; "
               . "tmp=\$(mktemp); trap 'rm -f \"\$tmp\"' EXIT; "
               . "fetch_subscription_to_file " . shell_quote($url) . " \"\$tmp\" || { echo 'FETCH_FAIL'; exit 2; }; "
               . "perl proxy/render-singbox.pl --mode node --sub-file \"\$tmp\" --list";
    my ($rc, $out) = run_bash_capture($script);
    if ($rc != 0) {
        return { ok => JSON::PP::false, error => ($out =~ /FETCH_FAIL/ ? '拉取订阅链接失败，请检查链接或网络' : "订阅解析失败：$out") };
    }
    my @nodes;
    for my $ln (split /\r?\n/, $out) {
        next unless $ln =~ /\t/;
        my ($idx, $proto, $ep, $nm) = split /\t/, $ln, 4;
        push @nodes, { index => $idx, proto => $proto, endpoint => $ep, name => ($nm // '') };
    }
    return { ok => JSON::PP::false, error => '订阅中未解析出可用节点' } unless @nodes;
    return { ok => JSON::PP::true, nodes => \@nodes };
}

sub handle_precheck {
    my ($body) = @_;
    my $mode = $body->{mode} // 'node';
    my $port = $body->{port} // '7890';
    my $nurl = $body->{node_url} // '';
    my $subn = $body->{sub_node} // '';

    my $script = "set -e; cd " . shell_quote($ROOT) . "; . mac/lib-instance.sh; "
               . "tmp_sb=\$(mktemp); trap 'stop_singbox_bridge; rm -f \"\$tmp_sb\"' EXIT; ";
    if ($mode eq 'node') {
        $script .= "render_node_url_to_singbox " . shell_quote($nurl) . " " . shell_quote($subn) . " \"\$tmp_sb\" 0 >/dev/null || { echo 'ERR:无法解析该节点或订阅链接'; exit 2; }; "
                 . "docker run --rm -i ghcr.io/sagernet/sing-box:latest check -c /dev/stdin <\"\$tmp_sb\" >/dev/null 2>&1 || { echo 'ERR:节点参数未通过 sing-box 校验'; exit 2; }; "
                 . "start_singbox_bridge \"\$tmp_sb\" || { echo 'ERR:无法启动测试容器（请确认 Docker Desktop 已运行）'; exit 2; }; "
                 . "TEST_PROXY=\"127.0.0.1:\$BRIDGE_PORT\"; SUMMARY=\"\$RENDERED_NODE_SUMMARY\"; ";
    } else {
        $script .= "ans=" . shell_quote($port) . "; ans=\"\${ans// /}\"; ans=\"\${ans#*://}\"; ans=\"\${ans%/}\"; "
                 . "if [[ \"\$ans\" =~ ^[0-9]{1,5}\$ ]]; then TEST_PROXY=\"127.0.0.1:\$ans\"; SUMMARY=\"本机端口 \$ans\"; "
                 . "elif [[ \"\$ans\" =~ ^([A-Za-z0-9.-]+):([0-9]{1,5})\$ ]]; then h=\"\${BASH_REMATCH[1]}\"; p=\"\${BASH_REMATCH[2]}\"; [ \"\$h\" = host.docker.internal ] || [ \"\$h\" = localhost ] && h=127.0.0.1; TEST_PROXY=\"\$h:\$p\"; SUMMARY=\"\$h:\$p\"; "
                 . "else echo 'ERR:端口格式无效（填如 7890 或 IP:端口）'; exit 2; fi; ";
    }
    $script .= "code=\$(curl -s -o /dev/null -m 9 -w '%{http_code}' --socks5-hostname \"\$TEST_PROXY\" https://www.gstatic.com/generate_204 2>/dev/null || true); "
             . "[ \"\$code\" = 204 ] || { echo 'ERR:隧道连接超时或端口未连通（generate_204 未返回 204）'; exit 3; }; "
             . "instance_proxy_addr() { printf '%s' \"\$TEST_PROXY\"; }; "
             . "dc() { return 1; }; "
             . "probe_proxy_geoip || { echo 'ERR:已连通但未能读取出口 GeoIP'; exit 3; }; "
             . "lang=\$(compute_english_lang \"\$PROBED_CC\" \"\$PROBED_TZ\"); "
             . "unsup=0; is_claude_unsupported_cc \"\$PROBED_CC\" && unsup=1; "
             . "cn=\$(country_cn_name \"\$PROBED_CC\"); "
             . "printf 'OK|%s|%s|%s|%s|%s|%s|%s|%s\\n' \"\$SUMMARY\" \"\$PROBED_IP\" \"\$PROBED_CC\" \"\$cn\" \"\$PROBED_CITY\" \"\$PROBED_TZ\" \"\$lang\" \"\$unsup\"";

    my ($rc, $out) = run_bash_capture($script);
    if ($out =~ /OK\|([^\n]+)/) {
        my ($sum, $ip, $cc, $cn, $city, $tz, $lang, $unsup) = split /\|/, $1, 8;
        $unsup =~ s/\s+//g if defined $unsup;
        return {
            ok               => JSON::PP::true,
            reachable        => JSON::PP::true,
            summary          => $sum,
            ip               => $ip,
            country          => $cc,
            country_cn       => $cn,
            city             => $city,
            timezone         => $tz,
            lang             => $lang,
            claude_supported => (($unsup // '0') eq '1' ? JSON::PP::false : JSON::PP::true),
        };
    }
    my $err = '节点或代理未能连通';
    if ($out =~ /ERR:([^\r\n]+)/) { $err = $1; }
    return { ok => JSON::PP::false, reachable => JSON::PP::false, error => $err };
}

sub handle_create {
    my ($body) = @_;
    my $raw_title = $body->{display_name} // $body->{name} // '';
    $raw_title =~ s/^\s+|\s+$//g;
    $raw_title =~ s/[\r\n]+/ /g;
    return { ok => JSON::PP::false, error => '请输入环境名称（支持中文或英文）' } unless length $raw_title;

    my $req_slug = $body->{slug} // $body->{name} // '';
    $req_slug =~ s/^\s+|\s+$//g;
    my $name;
    if ($req_slug =~ /^[a-z0-9][a-z0-9-]*$/ && $req_slug ne 'default' && $req_slug ne 'all' && $req_slug ne 'guest') {
        return { ok => JSON::PP::false, error => "环境标识「$req_slug」已经存在，请换一个" }
            if d_exists("$ROOT/instances/$req_slug");
        $name = $req_slug;
    } else {
        $name = generate_unique_slug($raw_title);
    }

    my $note = $body->{note} // '';
    my $mode = $body->{mode} // 'node';
    my $port = $body->{port} // '7890';
    my $nurl = $body->{node_url} // '';
    my $subn = $body->{sub_node} // '';
    my $hr   = $body->{hostrun} ? '1' : '0';
    $note =~ s/[\r\n]+/ /g;

    my $prep = "set -e; cd " . shell_quote($ROOT) . "; . mac/lib-instance.sh; "
             . "base_env='.env'; [ -f \"\$base_env\" ] || base_env='.env.example'; "
             . "base_sb='proxy/sing-box.json'; [ -f \"\$base_sb\" ] || base_sb='proxy/sing-box.json.example'; "
             . "dir=\"instances/$name\"; mkdir -p \"\$dir\"; "
             . "cp \"\$base_env\" \"\$dir/.env\"; cp \"\$base_sb\" \"\$dir/sing-box.json\"; chmod 600 \"\$dir/.env\"; "
             . "instance_use " . shell_quote($name) . "; "
             . "dp=\$(free_port); "
             . "set_env DESKTOP_PORT \"\$dp\"; "
             . "set_env BOX_HOSTNAME \"\$(gen_hostname)\"; "
             . "set_env BOX_DISPLAY_NAME " . shell_quote($raw_title) . "; "
             . "set_env BOX_NOTE " . shell_quote($note) . "; "
             . "set_env DATA_VOLUME " . shell_quote("desktop-${name}_config") . "; "
             . "set_env SINGBOX_CONFIG " . shell_quote("./instances/$name/sing-box.json") . "; "
             . "set_env DATA_DIR ''; "
             . "set_env HOSTRUN_ENABLED '$hr'; "
             . "set_env BOX_COUNTRY auto; set_env BOX_CITY ''; set_env BOX_TZ auto; set_env BOX_LANG auto; set_env BOX_LOCKED_IP ''; ";

    if ($mode eq 'node') {
        $prep .= "set_env PROXY_MODE node; set_env PROXY_NODE_URL " . shell_quote($nurl) . "; "
               . "set_env PROXY_SUB_NODE " . shell_quote($subn) . "; set_env PROXY_URL ''; ";
    } else {
        $prep .= "set_env PROXY_MODE port; set_env PROXY_PORT " . shell_quote($port) . "; "
               . "set_env PROXY_NODE_URL ''; set_env PROXY_SUB_NODE ''; ";
    }
    $prep .= "sync_outlet_from_env";

    my ($rc, $out) = run_bash_capture($prep);
    if ($rc != 0) {
        run_bash_capture("rm -rf " . shell_quote("$ROOT/instances/$name"));
        return { ok => JSON::PP::false, error => "创建环境配置失败：$out" };
    }

    my $task_cmd = "set -e; cd " . shell_quote($ROOT) . "; "
                 . "export AUTO_DEPLOY=1 NO_BROWSER=0; "
                 . ". mac/lib-instance.sh; ensure_docker; start_instance " . shell_quote($name);
    my $tid = start_async_task($task_cmd);
    return { ok => JSON::PP::true, name => $name, display_name => $raw_title, task_id => $tid };
}

sub handle_adopt_volume {
    my ($body) = @_;
    my $vol       = $body->{volume} // '';
    my $raw_title = $body->{name}   // '';
    $raw_title =~ s/^\s+|\s+$//g;
    return { ok => JSON::PP::false, error => '数据卷名称无效' } unless $vol =~ /^[A-Za-z0-9][A-Za-z0-9_.-]*$/ && lc($vol) ne 'goldcage_guest_profile';
    return { ok => JSON::PP::false, error => '请输入环境名称' } unless length $raw_title;

    my ($vrc) = run_bash_capture("docker volume inspect " . shell_quote($vol) . " >/dev/null 2>&1");
    return { ok => JSON::PP::false, error => "找不到数据卷 $vol" } unless $vrc == 0;

    my ($mrc, $mout) = run_bash_capture(
        "docker run --rm -v " . shell_quote("$vol:/cfg:ro") . " --entrypoint sh ghcr.io/sagernet/sing-box:latest -c "
        . shell_quote('if [ -f /cfg/.region ] && [ ! -L /cfg/.region ]; then while IFS== read -r k v0; do v0=$(printf "%s" "$v0" | tr -d "\042\r|"); case "$k" in SAVED_COUNTRY) SAVED_COUNTRY="$v0";; SAVED_IP) SAVED_IP="$v0";; SAVED_CITY) SAVED_CITY="$v0";; SAVED_TZ) SAVED_TZ="$v0";; SAVED_LANG) SAVED_LANG="$v0";; esac; done < /cfg/.region; fi; printf "%s|%s|%s|%s|%s\n" "$SAVED_COUNTRY" "$SAVED_CITY" "$SAVED_TZ" "$SAVED_LANG" "$SAVED_IP"')
    );
    $mout =~ s/\r?\n$//;
    my ($scc, $scity, $stz, $slang, $sip) = split /\|/, ($mout // ''), 5;

    if ($raw_title eq 'default') {
        my $cmd = "set -e; cd " . shell_quote($ROOT) . "; . mac/lib-instance.sh; "
                . "[ -f .env ] || { cp .env.example .env && chmod 600 .env; }; "
                . "ENV_FILE=.env; set_env DATA_VOLUME " . shell_quote($vol) . "; set_env DATA_DIR ''; "
                . ($scc   ? "set_env BOX_COUNTRY "   . shell_quote($scc)   . "; " : "")
                . ($scity ? "set_env BOX_CITY "      . shell_quote($scity) . "; " : "")
                . ($stz   ? "set_env BOX_TZ "        . shell_quote($stz)   . "; " : "")
                . ($slang ? "set_env BOX_LANG "      . shell_quote($slang) . "; " : "")
                . ($sip   ? "set_env BOX_LOCKED_IP " . shell_quote($sip)   . "; " : "")
                . "set_env BOX_NOTE " . shell_quote("认领自历史数据卷 $vol");
        my ($rc, $out) = run_bash_capture($cmd);
        return $rc == 0 ? { ok => JSON::PP::true } : { ok => JSON::PP::false, error => $out };
    }

    my $slug = generate_unique_slug($raw_title);
    my $prep = "set -e; cd " . shell_quote($ROOT) . "; . mac/lib-instance.sh; "
             . "base_env='.env'; [ -f \"\$base_env\" ] || base_env='.env.example'; "
             . "base_sb='proxy/sing-box.json'; [ -f \"\$base_sb\" ] || base_sb='proxy/sing-box.json.example'; "
             . "dir=\"instances/$slug\"; mkdir -p \"\$dir\"; "
             . "cp \"\$base_env\" \"\$dir/.env\"; cp \"\$base_sb\" \"\$dir/sing-box.json\"; chmod 600 \"\$dir/.env\"; "
             . "instance_use " . shell_quote($slug) . "; "
             . "dp=\$(free_port); set_env DESKTOP_PORT \"\$dp\"; "
             . "set_env BOX_HOSTNAME \"\$(gen_hostname)\"; "
             . "set_env BOX_DISPLAY_NAME " . shell_quote($raw_title) . "; "
             . "set_env DATA_VOLUME " . shell_quote($vol) . "; "
             . "set_env SINGBOX_CONFIG " . shell_quote("./instances/$slug/sing-box.json") . "; "
             . "set_env DATA_DIR ''; "
             . "set_env BOX_NOTE " . shell_quote("认领自历史数据卷 $vol") . "; "
             . "set_env BOX_COUNTRY "   . shell_quote($scc   || 'auto') . "; "
             . "set_env BOX_CITY "      . shell_quote($scity || '')     . "; "
             . "set_env BOX_TZ "        . shell_quote($stz   || 'auto') . "; "
             . "set_env BOX_LANG "      . shell_quote($slang || 'auto') . "; "
             . "set_env BOX_LOCKED_IP " . shell_quote($sip   || '');
    my ($rc, $out) = run_bash_capture($prep);
    return $rc == 0 ? { ok => JSON::PP::true } : { ok => JSON::PP::false, error => $out };
}

sub handle_update_outlet {
    my ($body) = @_;
    my $t    = resolve_target_env($body->{instance} // 'default');
    return { ok => JSON::PP::false, error => '无效或保留的实例' } unless $t;
    my $wdir = f_exists("$t->{workdir}/mac/lib-instance.sh") ? $t->{workdir} : $ROOT;
    my $inst = $t->{inst_arg};
    my $disp = $body->{display_name};
    my $note = $body->{note} // '';
    my $mode = $body->{mode} // 'node';
    my $port = $body->{port} // '7890';
    my $nurl = $body->{node_url} // '';
    my $subn = $body->{sub_node} // '';
    $note =~ s/[\r\n]+/ /g;

    my $upd = "set -e; cd " . shell_quote($wdir) . "; . mac/lib-instance.sh; "
            . "if [ " . shell_quote($inst) . " = default ] && [ ! -f .env ] && [ -f .env.example ]; then cp .env.example .env; chmod 600 .env; fi; "
            . "instance_use " . shell_quote($inst) . "; "
            . "PROJECT=" . shell_quote($t->{project}) . "; "
            . "set_env BOX_NOTE " . shell_quote($note) . "; ";
    if (defined($disp) && length($disp)) {
        $disp =~ s/[\r\n]+/ /g;
        $upd .= "set_env BOX_DISPLAY_NAME " . shell_quote($disp) . "; ";
    }
    if ($mode eq 'node') {
        $upd .= "set_env PROXY_MODE node; set_env PROXY_NODE_URL " . shell_quote($nurl) . "; set_env PROXY_SUB_NODE " . shell_quote($subn) . "; set_env PROXY_URL ''; ";
    } else {
        $upd .= "set_env PROXY_MODE port; set_env PROXY_PORT " . shell_quote($port) . "; set_env PROXY_NODE_URL ''; set_env PROXY_SUB_NODE ''; ";
    }
    $upd .= "rm -f \"\$(instance_proxy_applied_file)\"; sync_outlet_from_env; "
          . "if [ -n \"\$(dc ps -q net 2>/dev/null)\" ]; then "
          . "  if probe_proxy_geoip && ! is_claude_unsupported_cc \"\$PROBED_CC\"; then "
          . "    cur_tz=\$(get_env BOX_TZ); "
          . "    if [ -n \"\$cur_tz\" ] && [ \"\$cur_tz\" != auto ]; then set_env BOX_LOCKED_IP \"\$PROBED_IP\"; fi; "
          . "  fi; "
          . "fi";

    my ($rc, $out) = run_bash_capture($upd);
    if ($rc != 0) {
        return { ok => JSON::PP::false, error => "更新网络出口失败：$out" };
    }
    return { ok => JSON::PP::true, message => $out };
}

sub handle_action {
    my ($body) = @_;
    my $t    = resolve_target_env($body->{instance} // 'default');
    return { ok => JSON::PP::false, error => '无效或保留的实例' } unless $t;
    my $wdir = f_exists("$t->{workdir}/mac/lib-instance.sh") ? $t->{workdir} : $ROOT;
    my $inst = $t->{inst_arg};
    my $proj = $t->{project};
    my $dprt = $t->{desktop_port} || ($proj =~ /^goldcage-author/ ? 3317 : 3000);
    my $act  = $body->{action} // '';

    if ($act eq 'start') {
        my $task_cmd = "set -e; cd " . shell_quote($wdir) . "; "
                     . "export AUTO_DEPLOY=1 NO_BROWSER=0; "
                     . ". mac/lib-instance.sh; ensure_docker; "
                     . "if [ " . shell_quote($inst) . " = default ] && [ ! -f proxy/sing-box.json ]; then sync_outlet_from_env; fi; "
                     . "start_instance " . shell_quote($inst);
        my $tid = start_async_task($task_cmd);
        return { ok => JSON::PP::true, task_id => $tid };
    }

    if ($act eq 'stop') {
        my ($rc, $out) = run_bash_capture("cd " . shell_quote($wdir) . " && . mac/lib-instance.sh && instance_use " . shell_quote($inst) . " && PROJECT=" . shell_quote($proj) . " && dc stop");
        return $rc == 0 ? { ok => JSON::PP::true } : { ok => JSON::PP::false, error => $out };
    }

    # open-check：仅做出口 IP 与地区安全核验并返回桌面 URL，由前端直接通过 window.open / location.href 零延迟打开独立 App 窗口
    if ($act eq 'open') {
        my $chk = "set -e; cd " . shell_quote($wdir) . "; . mac/lib-instance.sh; "
                . "instance_use " . shell_quote($inst) . "; PROJECT=" . shell_quote($proj) . "; "
                . "port=\$(get_env DESKTOP_PORT); port=\${port:-$dprt}; "
                . "locked=\$(get_env BOX_LOCKED_IP); "
                . "if probe_proxy_geoip; then "
                . "  unsup=0; is_claude_unsupported_cc \"\$PROBED_CC\" && unsup=1; "
                . "  printf 'GEO|%s|%s|%s|%s|%s|%s|%s\\n' \"\$port\" \"\$locked\" \"\$PROBED_IP\" \"\$PROBED_CC\" \"\$PROBED_CITY\" \"\$PROBED_TZ\" \"\$unsup\"; "
                . "else printf 'NOGEO|%s|%s\\n' \"\$port\" \"\$locked\"; fi";
        my ($rc, $out) = run_bash_capture($chk);
        if ($out =~ /GEO\|([^\n]+)/) {
            my ($prt, $locked, $ip, $cc, $city, $tz, $unsup) = split /\|/, $1, 7;
            $unsup =~ s/\s+//g if defined $unsup;
            if (($unsup // '0') eq '1') {
                return {
                    ok => JSON::PP::true, blocked => JSON::PP::true, reason => 'unsupported_region',
                    url => "http://127.0.0.1:$prt",
                    locked_ip => $locked, current_ip => $ip, current_country => $cc, current_city => $city, current_tz => $tz,
                };
            }
            if (length($locked) && length($ip) && $ip ne $locked) {
                return {
                    ok => JSON::PP::true, blocked => JSON::PP::true, reason => 'ip_changed',
                    url => "http://127.0.0.1:$prt",
                    locked_ip => $locked, current_ip => $ip, current_country => $cc, current_city => $city, current_tz => $tz,
                };
            }
            return { ok => JSON::PP::true, opened => JSON::PP::true, url => "http://127.0.0.1:$prt" };
        }
        if ($out =~ /NOGEO\|(\d+)\|([^\r\n]*)/) {
            my ($prt, $locked) = ($1, $2);
            return {
                ok => JSON::PP::true, blocked => JSON::PP::true, reason => 'probe_failed',
                url => "http://127.0.0.1:$prt",
                locked_ip => $locked, current_ip => '', current_country => '', current_city => '', current_tz => '',
            };
        }
        return { ok => JSON::PP::false, error => "校验出口状态失败：$out" };
    }

    if ($act eq 'accept-ip-and-open') {
        my $nip = $body->{new_ip} // '';
        my $ncc = $body->{country} // '';
        my $cmd = "set -e; cd " . shell_quote($wdir) . "; . mac/lib-instance.sh; instance_use " . shell_quote($inst) . "; "
                . "port=\$(get_env DESKTOP_PORT); port=\${port:-$dprt}; "
                . "if [ -n " . shell_quote($nip) . " ] && ! is_claude_unsupported_cc " . shell_quote($ncc) . "; then set_env BOX_LOCKED_IP " . shell_quote($nip) . "; fi; "
                . "printf 'PORT|%s\\n' \"\$port\"";
        my ($rc, $out) = run_bash_capture($cmd);
        my $prt = ($out =~ /PORT\|(\d+)/) ? $1 : $dprt;
        return { ok => JSON::PP::true, opened => JSON::PP::true, url => "http://127.0.0.1:$prt" };
    }

    if ($act eq 'claude-terminal') {
        # 生成一次性可执行 .command 跳板脚本并用 macOS 原生 open 打开 Terminal.app（无需 Automation AppleEvents 弹窗授权也能 100% 唤起终端！）
        my $launcher_cmd = "$TASK_DIR/open-claude-$inst.command";
        my $content = "#!/bin/bash\n"
                    . "cd " . shell_quote($wdir) . " || exit 1\n"
                    . "exec ./mac/claude.command --instance " . shell_quote($inst) . "\n";
        if (open(my $cfh, '>:raw', fs_bytes($launcher_cmd))) {
            print $cfh fs_bytes($content);
            close($cfh);
            chmod(0755, fs_bytes($launcher_cmd));
        }
        my ($rc, $out) = run_bash_capture("open -a Terminal " . shell_quote($launcher_cmd));
        return $rc == 0 ? { ok => JSON::PP::true } : { ok => JSON::PP::false, error => $out };
    }

    if ($act eq 'box-check') {
        my ($rc, $out) = run_bash_capture("docker compose -p " . shell_quote($proj) . " --env-file " . shell_quote($t->{env_file}) . " -f " . shell_quote("$wdir/compose.yaml") . " exec -T -u root desktop /usr/local/bin/box-check");
        return $rc == 0 ? { ok => JSON::PP::true, output => $out } : { ok => JSON::PP::false, error => $out };
    }

    if ($act eq 'delete') {
        return { ok => JSON::PP::false, error => '默认或跨目录既有环境不支持在此直接删除' } if $t->{is_ext} || $inst eq 'default';
        return { ok => JSON::PP::false, error => '环境名校验不一致' } if ($body->{confirm_name} // '') ne $inst;
        my $del = "set -e; cd " . shell_quote($wdir) . "; . mac/lib-instance.sh; instance_use " . shell_quote($inst) . "; "
                . "vol=\$(get_env DATA_VOLUME); dc down >/dev/null 2>&1 || true; "
                . "[ -n \"\$vol\" ] && docker volume rm \"\$vol\" >/dev/null 2>&1 || true; "
                . "rm -rf " . shell_quote("$wdir/instances/$inst");
        my ($rc, $out) = run_bash_capture($del);
        return $rc == 0 ? { ok => JSON::PP::true } : { ok => JSON::PP::false, error => $out };
    }

    return { ok => JSON::PP::false, error => "未知操作: $act" };
}

sub handle_task_status {
    my ($qs) = @_;
    my ($tid) = ($qs =~ /(?:^|&)id=([a-zA-Z0-9_]+)/);
    return { ok => JSON::PP::false, error => '缺少任务 id' } unless $tid;
    my $log_file  = "$TASK_DIR/$tid.log";
    my $code_file = "$TASK_DIR/$tid.exit";
    return { ok => JSON::PP::false, error => '任务不存在' } unless f_exists($log_file);
    my $log = read_file_utf8($log_file);
    if (f_exists($code_file)) {
        my $ec = int(read_file_utf8($code_file) || 0);
        return { ok => JSON::PP::true, running => JSON::PP::false, exit_code => $ec, log => $log };
    }
    return { ok => JSON::PP::true, running => JSON::PP::true, exit_code => 0, log => $log };
}

sub send_http {
    my ($client, $status, $ctype, $bytes) = @_;
    my $len = length($bytes);
    my $hdr = "HTTP/1.1 $status\r\n"
            . "Content-Type: $ctype\r\n"
            . "Content-Length: $len\r\n"
            . "Cache-Control: no-store\r\n"
            . "X-Content-Type-Options: nosniff\r\n"
            . "Connection: close\r\n\r\n";
    print $client $hdr, $bytes;
}

sub send_json {
    my ($client, $code, $obj) = @_;
    my $b = JSON::PP->new->utf8->encode($obj);
    send_http($client, $code, 'application/json; charset=utf-8', $b);
}

while (my $client = $server->accept()) {
    eval {
        $client->autoflush(1);
        my $req_line = <$client>;
        return unless defined $req_line && $req_line =~ /^([A-Z]+)\s+(\S+)\s+HTTP\//;
        my ($method, $target) = ($1, $2);
        my ($path, $qs) = split /\?/, $target, 2;
        $qs //= '';

        my %headers;
        while (my $hline = <$client>) {
            $hline =~ s/\r?\n$//;
            last if $hline eq '';
            if ($hline =~ /^([^:]+):\s*(.*)$/) {
                $headers{lc($1)} = $2;
            }
        }

        my $host = $headers{host} // '';
        if (($host ne "127.0.0.1:$PORT" && $host ne "localhost:$PORT") ||
            ($headers{origin} && $headers{origin} ne "http://$host")) {
            send_json($client, '403 Forbidden', { ok => JSON::PP::false, error => 'Local launcher only' });
            return;
        }

        my $body_raw = '';
        my $clen = int($headers{'content-length'} // 0);
        if ($clen > 0 && $clen < 1048576) {
            my $rem = $clen;
            while ($rem > 0) {
                my $chunk = '';
                my $n = read($client, $chunk, $rem);
                last unless $n;
                $body_raw .= $chunk;
                $rem -= $n;
            }
        }

        if ($method eq 'GET' && $path eq '/api/ping') {
            send_json($client, '200 OK', { ok => JSON::PP::true, pid => $$ });
            return;
        }

        if ($method eq 'GET' && ($path eq '/' || $path eq '/index.html')) {
            my $html = read_file_utf8("$ROOT/launcher/ui/index.html");
            my $inject = qq{<script>window.__GC_TOKEN__="$BOOT_TOKEN";</script>};
            $html =~ s#<head>#<head>$inject#;
            send_http($client, '200 OK', 'text/html; charset=utf-8', fs_bytes($html));
            return;
        }

        my $tok = $headers{'x-goldcage-token'} // '';
        if ($tok ne $BOOT_TOKEN) {
            send_json($client, '403 Forbidden', { ok => JSON::PP::false, error => 'Invalid launcher token' });
            return;
        }

        if ($method eq 'GET' && $path eq '/api/state') {
            send_json($client, '200 OK', build_state());
            return;
        }
        if ($method eq 'GET' && $path eq '/api/task') {
            send_json($client, '200 OK', handle_task_status($qs));
            return;
        }

        if ($method eq 'POST') {
            my $jbody = {};
            if (length $body_raw) {
                $jbody = eval { decode_json($body_raw) } // {};
            }
            if ($path eq '/api/rename')        { send_json($client, '200 OK', handle_rename($jbody)); return; }
            if ($path eq '/api/parse-sub')     { send_json($client, '200 OK', handle_parse_sub($jbody)); return; }
            if ($path eq '/api/precheck')      { send_json($client, '200 OK', handle_precheck($jbody)); return; }
            if ($path eq '/api/create')        { send_json($client, '200 OK', handle_create($jbody)); return; }
            if ($path eq '/api/adopt-volume')  { send_json($client, '200 OK', handle_adopt_volume($jbody)); return; }
            if ($path eq '/api/update-outlet') { send_json($client, '200 OK', handle_update_outlet($jbody)); return; }
            if ($path eq '/api/action')        { send_json($client, '200 OK', handle_action($jbody)); return; }
        }

        send_json($client, '404 Not Found', { ok => JSON::PP::false, error => 'Not found' });
    };
    close($client);
}
