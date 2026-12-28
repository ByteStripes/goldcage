#!/usr/bin/perl
# GoldCage 启动器本地后台管理服务（macOS 原生 Perl 标准库实现，零第三方依赖）
# 仅监听 127.0.0.1，通过随机启动 Token + 无 CORS 头防御外部网页跨站请求（CSRF）。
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

my $ROOT = abs_path(dirname(abs_path($0)) . '/..');
chdir($ROOT) or die "无法进入项目目录 $ROOT: $!\n";

my $REQ_PORT = int($ENV{LAUNCHER_PORT} // 3399);
my $STATE_FILE = "$ROOT/.launcher-state";
my $TASK_DIR   = "$ROOT/.launcher-tasks";
mkdir($TASK_DIR, 0700) unless -d $TASK_DIR;

# 生成 32 位随机防跨站 Token
my @HEX = ('0'..'9', 'a'..'f');
my $BOOT_TOKEN = join('', map { $HEX[int(rand(16))] } 1..32);

$SIG{CHLD} = 'IGNORE';
$SIG{PIPE} = 'IGNORE';

# 绑定 127.0.0.1 可用端口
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

if (open my $sf, '>:raw', $STATE_FILE) {
    chmod 0600, $STATE_FILE;
    print $sf "$$:$PORT\n";
    close $sf;
}

END {
    if (-f $STATE_FILE) {
        if (open my $fh, '<:raw', $STATE_FILE) {
            my $line = <$fh> // '';
            close $fh;
            unlink $STATE_FILE if $line =~ /^$$:/;
        }
    }
}

print "GoldCage Launcher listening on http://127.0.0.1:$PORT\n";

sub read_file_utf8 {
    my ($p) = @_;
    open my $fh, '<:raw', $p or return '';
    local $/; my $s = <$fh>; close $fh;
    utf8::decode($s);
    return $s;
}

sub read_env_map {
    my ($p) = @_;
    my %m;
    return \%m unless -f $p;
    for my $line (split /\r?\n/, read_file_utf8($p)) {
        next if $line =~ /^\s*#/ || $line !~ /^([A-Za-z0-9_]+)=(.*)$/;
        $m{$1} = $2;
    }
    return \%m;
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
    my $cmd = "/bin/bash -c " . shell_quote($script) . " 2>&1";
    my $out = `$cmd`;
    my $rc  = $? >> 8;
    utf8::decode($out);
    return ($rc, $out);
}

sub start_async_task {
    my ($bash_body) = @_;
    my $tid = sprintf("t_%d_%04d", time(), int(rand(10000)));
    my $log_file  = "$TASK_DIR/$tid.log";
    my $code_file = "$TASK_DIR/$tid.exit";
    if (open(my $lf, '>:raw', $log_file)) { close($lf); }

    my $pid = fork();
    if (defined($pid) && $pid == 0) {
        close($server);
        open STDIN,  '<', '/dev/null';
        open STDOUT, '>>:raw', $log_file;
        open STDERR, '>&STDOUT';
        chdir($ROOT);
        my $rc = system('/bin/bash', '-c', $bash_body);
        my $exit_code = ($rc == -1) ? 1 : ($rc >> 8);
        if (open my $cf, '>:raw', $code_file) {
            print $cf "$exit_code\n";
            close $cf;
        }
        POSIX::_exit(0);
    }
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
    return ('', '', '') unless -f $sb_path;
    my $raw = read_file_utf8($sb_path);
    my $j = eval { decode_json( do { my $b = $raw; utf8::encode($b); $b } ) };
    return ('', '', '') unless ref($j) eq 'HASH' && ref($j->{outbounds}) eq 'ARRAY' && @{ $j->{outbounds} };
    my $ob = $j->{outbounds}[0];
    my $proto = $ob->{type} // '';
    my $srv   = $ob->{server} // '';
    my $prt   = $ob->{server_port} // (ref($ob->{server_ports}) eq 'ARRAY' ? join(',', @{ $ob->{server_ports} }) : '');
    my $ep    = ($srv eq 'host.docker.internal') ? "127.0.0.1:$prt" : ($srv ? "$srv:$prt" : '');
    return ($proto, $ep, $ob->{tag} // '');
}

sub build_state {
    my $prefix = get_project_prefix();
    my ($author_rc) = run_bash_capture("cd " . shell_quote($ROOT) . " && . mac/lib-instance.sh && is_author");
    my $is_author = ($author_rc == 0) ? JSON::PP::true : JSON::PP::false;

    # 确保默认 .env 已存在（未生成时从模板创建，但不阻塞弹窗）
    if (!-f "$ROOT/.env" && -f "$ROOT/.env.example") {
        run_bash_capture("cp .env.example .env && chmod 600 .env");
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
        my ($irc) = run_bash_capture("docker image inspect " . shell_quote($def_img) . " >/dev/null 2>&1");
        $image_ready = ($irc == 0) ? 1 : 0;
    }

    my @names = ('default');
    if (opendir(my $dh, "$ROOT/instances")) {
        for my $d (sort readdir($dh)) {
            next if $d =~ /^\./;
            push @names, $d if -f "$ROOT/instances/$d/.env";
        }
        closedir($dh);
    }

    my @instances;
    my ($run_cnt, $stop_cnt) = (0, 0);
    my $def_port_fallback = ($prefix eq 'goldcage-author') ? 3317 : 3000;

    for my $nm (@names) {
        my $ef = ($nm eq 'default') ? "$ROOT/.env" : "$ROOT/instances/$nm/.env";
        my $env = read_env_map($ef);
        my $prt = int($env->{DESKTOP_PORT} || $def_port_fallback);
        my $running = ($docker_running && is_port_open($prt)) ? 1 : 0;
        if ($running) { $run_cnt++; } else { $stop_cnt++; }

        my $sb_rel = $env->{SINGBOX_CONFIG} || ($nm eq 'default' ? './proxy/sing-box.json' : "./instances/$nm/sing-box.json");
        $sb_rel =~ s{^\./}{};
        my $sb_abs = "$ROOT/$sb_rel";
        my ($ob_proto, $ob_ep) = parse_singbox_summary($sb_abs);

        my $pmode = $env->{PROXY_MODE} || '';
        if (!$pmode) {
            if ($env->{PROXY_NODE_URL}) { $pmode = 'node'; }
            elsif ($ob_proto && $ob_proto ne 'socks') { $pmode = 'node'; }
            else { $pmode = 'port'; }
        }
        my $pport = $env->{PROXY_PORT} || '';
        if (!$pport && $ob_proto eq 'socks' && $ob_ep =~ /:(\d+)$/) { $pport = $1; }
        $pport ||= ($prefix eq 'goldcage-author' ? '3066' : '7890');

        my $node_url = $env->{PROXY_NODE_URL} // '';
        my $node_label = '';
        if ($node_url =~ /#(.+)$/) {
            $node_label = $1;
            $node_label =~ tr/+/ /;
            $node_label =~ s/%([0-9A-Fa-f]{2})/chr(hex($1))/eg;
            utf8::decode($node_label);
        }

        push @instances, {
            name                  => $nm,
            note                  => ($env->{BOX_NOTE} // ''),
            project               => ($nm eq 'default' ? $prefix : "$prefix-$nm"),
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
            locked_ip             => ($env->{BOX_LOCKED_IP} // ''),
            country               => ($env->{BOX_COUNTRY} // 'auto'),
            city                  => ($env->{BOX_CITY} // ''),
            timezone              => ($env->{BOX_TZ} // 'auto'),
            lang                  => ($env->{BOX_LANG} // 'auto'),
            hostname              => ($env->{BOX_HOSTNAME} // ''),
            data_volume           => ($env->{DATA_VOLUME} || ($nm eq 'default' ? 'desktop_config' : "desktop-${nm}_config")),
            hostrun_enabled       => (($env->{HOSTRUN_ENABLED} // '1') ne '0' ? JSON::PP::true : JSON::PP::false),
            scale                 => ($env->{BOX_SCALE} || '2'),
        };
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
        instances      => \@instances,
    };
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
    my $name = $body->{name} // '';
    my $note = $body->{note} // '';
    my $mode = $body->{mode} // 'node';
    my $port = $body->{port} // '7890';
    my $nurl = $body->{node_url} // '';
    my $subn = $body->{sub_node} // '';
    my $hr   = $body->{hostrun} ? '1' : '0';

    return { ok => JSON::PP::false, error => '环境名只能包含小写字母、数字和连字符' }
        unless $name =~ /^[a-z0-9][a-z0-9-]*$/ && $name ne 'default' && $name ne 'all';
    return { ok => JSON::PP::false, error => "环境「$name」已经存在" }
        if -d "$ROOT/instances/$name";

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
    return { ok => JSON::PP::true, task_id => $tid };
}

sub handle_update_outlet {
    my ($body) = @_;
    my $inst = $body->{instance} // 'default';
    my $note = $body->{note} // '';
    my $mode = $body->{mode} // 'node';
    my $port = $body->{port} // '7890';
    my $nurl = $body->{node_url} // '';
    my $subn = $body->{sub_node} // '';
    $note =~ s/[\r\n]+/ /g;

    my $upd = "set -e; cd " . shell_quote($ROOT) . "; . mac/lib-instance.sh; "
            . "if [ " . shell_quote($inst) . " = default ] && [ ! -f .env ] && [ -f .env.example ]; then cp .env.example .env; chmod 600 .env; fi; "
            . "instance_use " . shell_quote($inst) . "; "
            . "set_env BOX_NOTE " . shell_quote($note) . "; ";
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
    my $inst = $body->{instance} // 'default';
    my $act  = $body->{action} // '';
    my $same = $body->{same_window} ? 1 : 0;

    if ($act eq 'start') {
        my $task_cmd = "set -e; cd " . shell_quote($ROOT) . "; "
                     . "export AUTO_DEPLOY=1 NO_BROWSER=0; "
                     . ". mac/lib-instance.sh; ensure_docker; "
                     . "if [ " . shell_quote($inst) . " = default ] && [ ! -f proxy/sing-box.json ]; then sync_outlet_from_env; fi; "
                     . "start_instance " . shell_quote($inst);
        my $tid = start_async_task($task_cmd);
        return { ok => JSON::PP::true, task_id => $tid };
    }

    if ($act eq 'stop') {
        my ($rc, $out) = run_bash_capture("cd " . shell_quote($ROOT) . " && . mac/lib-instance.sh && instance_use " . shell_quote($inst) . " && dc stop");
        return $rc == 0 ? { ok => JSON::PP::true } : { ok => JSON::PP::false, error => $out };
    }

    if ($act eq 'open') {
        my $chk = "set -e; cd " . shell_quote($ROOT) . "; . mac/lib-instance.sh; "
                . "instance_use " . shell_quote($inst) . "; "
                . "port=\$(get_env DESKTOP_PORT); port=\${port:-3000}; "
                . "locked=\$(get_env BOX_LOCKED_IP); "
                . "if probe_proxy_geoip; then "
                . "  unsup=0; is_claude_unsupported_cc \"\$PROBED_CC\" && unsup=1; "
                . "  printf 'GEO|%s|%s|%s|%s|%s|%s|%s\\n' \"\$port\" \"\$locked\" \"\$PROBED_IP\" \"\$PROBED_CC\" \"\$PROBED_CITY\" \"\$PROBED_TZ\" \"\$unsup\"; "
                . "else printf 'NOGEO|%s\\n' \"\$port\"; fi";
        my ($rc, $out) = run_bash_capture($chk);
        if ($out =~ /GEO\|([^\n]+)/) {
            my ($prt, $locked, $ip, $cc, $city, $tz, $unsup) = split /\|/, $1, 7;
            $unsup =~ s/\s+//g if defined $unsup;
            if (($unsup // '0') eq '1') {
                return {
                    ok => JSON::PP::true, blocked => JSON::PP::true, reason => 'unsupported_region',
                    locked_ip => $locked, current_ip => $ip, current_country => $cc, current_city => $city, current_tz => $tz,
                };
            }
            if (length($locked) && length($ip) && $ip ne $locked) {
                return {
                    ok => JSON::PP::true, blocked => JSON::PP::true, reason => 'ip_changed',
                    locked_ip => $locked, current_ip => $ip, current_country => $cc, current_city => $city, current_tz => $tz,
                };
            }
            if (!$same) {
                run_bash_capture("cd " . shell_quote($ROOT) . " && . mac/lib-instance.sh && open_desktop " . shell_quote($prt));
            }
            return { ok => JSON::PP::true, opened => JSON::PP::true, url => "http://127.0.0.1:$prt" };
        }
        return { ok => JSON::PP::false, error => "无法验证实例 $inst 的出口状态，请确认容器与节点正常" };
    }

    if ($act eq 'accept-ip-and-open') {
        my $nip = $body->{new_ip} // '';
        my $ncc = $body->{country} // '';
        my $cmd = "set -e; cd " . shell_quote($ROOT) . "; . mac/lib-instance.sh; instance_use " . shell_quote($inst) . "; "
                . "port=\$(get_env DESKTOP_PORT); port=\${port:-3000}; "
                . "if [ -n " . shell_quote($nip) . " ] && ! is_claude_unsupported_cc " . shell_quote($ncc) . "; then set_env BOX_LOCKED_IP " . shell_quote($nip) . "; fi; "
                . ($same ? "" : "open_desktop \"\$port\"; ")
                . "printf 'PORT|%s\\n' \"\$port\"";
        my ($rc, $out) = run_bash_capture($cmd);
        my $prt = ($out =~ /PORT\|(\d+)/) ? $1 : '3000';
        return { ok => JSON::PP::true, opened => JSON::PP::true, url => "http://127.0.0.1:$prt" };
    }

    if ($act eq 'claude-terminal') {
        my $cmd_line = "cd " . shell_quote($ROOT) . " && ./mac/claude.command --instance " . shell_quote($inst);
        my $osa = 'tell application "Terminal" to activate' . "\n"
                . 'tell application "Terminal" to do script ' . '"' . ($cmd_line =~ s/([\\"])/\\$1/gr) . '"';
        my ($rc, $out) = run_bash_capture("osascript -e " . shell_quote($osa));
        return $rc == 0 ? { ok => JSON::PP::true } : { ok => JSON::PP::false, error => $out };
    }

    if ($act eq 'box-check') {
        my ($rc, $out) = run_bash_capture("cd " . shell_quote($ROOT) . " && . mac/lib-instance.sh && instance_use " . shell_quote($inst) . " && dc exec -T -u root desktop /usr/local/bin/box-check");
        return $rc == 0 ? { ok => JSON::PP::true, output => $out } : { ok => JSON::PP::false, error => $out };
    }

    if ($act eq 'delete') {
        return { ok => JSON::PP::false, error => '默认环境 default 不能删除' } if $inst eq 'default';
        return { ok => JSON::PP::false, error => '环境名校验不一致' } if ($body->{confirm_name} // '') ne $inst;
        my $del = "set -e; cd " . shell_quote($ROOT) . "; . mac/lib-instance.sh; instance_use " . shell_quote($inst) . "; "
                . "vol=\$(get_env DATA_VOLUME); dc down >/dev/null 2>&1 || true; "
                . "[ -n \"\$vol\" ] && docker volume rm \"\$vol\" >/dev/null 2>&1 || true; "
                . "rm -rf " . shell_quote("$ROOT/instances/$inst");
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
    return { ok => JSON::PP::false, error => '任务不存在' } unless -f $log_file;
    my $log = read_file_utf8($log_file);
    if (-f $code_file) {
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
            utf8::encode($html);
            send_http($client, '200 OK', 'text/html; charset=utf-8', $html);
            return;
        }

        # 所有 API 均强制校验同源启动 Token，阻断任意外部网站跨站访问 127.0.0.1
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
            if ($path eq '/api/parse-sub')     { send_json($client, '200 OK', handle_parse_sub($jbody)); return; }
            if ($path eq '/api/precheck')      { send_json($client, '200 OK', handle_precheck($jbody)); return; }
            if ($path eq '/api/create')        { send_json($client, '200 OK', handle_create($jbody)); return; }
            if ($path eq '/api/update-outlet') { send_json($client, '200 OK', handle_update_outlet($jbody)); return; }
            if ($path eq '/api/action')        { send_json($client, '200 OK', handle_action($jbody)); return; }
        }

        send_json($client, '404 Not Found', { ok => JSON::PP::false, error => 'Not found' });
    };
    close($client);
}
