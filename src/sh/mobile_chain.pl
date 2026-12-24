use strict;
use warnings;
use utf8;
use Encode qw(decode_utf8 encode_utf8);
use JSON::PP ();
use MIME::Base64 qw(decode_base64 encode_base64);

binmode(STDOUT, ':encoding(UTF-8)');
binmode(STDERR, ':encoding(UTF-8)');
@ARGV = map { decode_utf8($_, 1) } @ARGV;

umask 0077;

# Fail closed for ambiguous YAML merge/escaped keys; enforce strict TLS cert verify on dedicated chained landing nodes.
sub unsafe_yaml_syntax {
    for (@_) {
        next if /^\s*#/;
        return 1 if /(?:^|[\s,{])(?:<<\s*:|"(?:[^"\\]|\\.)*\\[xXuU][^"]*"\s*:)/;
    }
    return 0;
}

sub unsafe_certificate {
    return 1 if unsafe_yaml_syntax(@_);
    for (@_) {
        next if /^\s*#/;
        return 1 if /skip-cert-verify['"]?\s*:(?!\s*(?:false|0|'false'|"false")\s*(?:[,}]|#|$))/i;
    }
    return 0;
}

sub check_tls_flags {
    my ($fields, $idx) = @_;
    for my $k (keys %$fields) {
        next unless $k =~ /^(?:insecure|allowInsecure|skip-cert-verify)$/i;
        fail("第 $idx 个节点禁止跳过证书校验。") unless ($fields->{$k} // '') =~ /^(?:false|0)$/i;
    }
}

sub fail {
    my ($msg) = @_;
    print STDERR "$msg\n";
    exit 1;
}

sub trim {
    my ($s) = @_;
    return '' unless defined $s;
    $s =~ s/^\s+//;
    $s =~ s/\s+$//;
    return $s;
}

sub yq {
    my ($s) = @_;
    $s = '' unless defined $s;
    fail('节点字段含换行或控制字符。') if $s =~ /[\x00-\x1F\x7F\x{2028}\x{2029}]/;
    $s =~ s/'/''/g;
    return "'$s'";
}

sub esc_re {
    my ($s) = @_;
    $s =~ s/([\\\^\$\.\|\?\*\+\(\)\[\]\{\}])/\\$1/g;
    return $s;
}

sub unquote_yaml {
    my ($s) = @_;
    return '' unless defined $s;
    my $t = trim($s);
    if (length($t) >= 2 && substr($t, 0, 1) eq "'" && substr($t, -1) eq "'") {
        my $in = substr($t, 1, length($t) - 2);
        $in =~ s/''/'/g;
        return $in;
    }
    if (length($t) >= 2 && substr($t, 0, 1) eq '"' && substr($t, -1) eq '"') {
        my $in = substr($t, 1, length($t) - 2);
        $in =~ s/\\"/"/g;
        $in =~ s/\\\\/\\/g;
        return $in;
    }
    $t =~ s/\s+#.*$//;
    return trim($t);
}

sub split_flow_list {
    my ($raw) = @_;
    my $t = trim($raw);
    $t =~ s/^\[//;
    $t =~ s/\]$//;
    my @res;
    my $cur = '';
    my ($in_sq, $in_dq) = (0, 0);
    my @chars = split //, $t;
    for (my $i = 0; $i < scalar(@chars); $i++) {
        my $ch = $chars[$i];
        if ($in_sq) {
            if ($ch eq "'" && $i + 1 < scalar(@chars) && $chars[$i + 1] eq "'") {
                $cur .= "''";
                $i++;
                next;
            }
            $in_sq = 0 if $ch eq "'";
            $cur .= $ch;
        } elsif ($in_dq) {
            if ($ch eq '\\' && $i + 1 < scalar(@chars)) {
                $cur .= $ch . $chars[$i + 1];
                $i++;
                next;
            }
            $in_dq = 0 if $ch eq '"';
            $cur .= $ch;
        } else {
            if ($ch eq "'") {
                $in_sq = 1;
                $cur .= $ch;
            } elsif ($ch eq '"') {
                $in_dq = 1;
                $cur .= $ch;
            } elsif ($ch eq ',') {
                my $v = unquote_yaml($cur);
                push @res, $v if $v ne '';
                $cur = '';
            } else {
                $cur .= $ch;
            }
        }
    }
    my $last = unquote_yaml($cur);
    push @res, $last if $last ne '';
    return @res;
}

sub read_utf8_lines {
    my ($path) = @_;
    open my $fh, '<:encoding(UTF-8)', $path or fail("读取文件失败：$path ($!)");
    my @lines;
    while (my $l = <$fh>) {
        $l =~ s/^\x{FEFF}// if !@lines;
        $l =~ s/\r?\n$//;
        push @lines, $l;
    }
    close $fh;
    return @lines;
}

sub write_utf8_file {
    my ($path, $text) = @_;
    $text =~ s/\r\n/\n/g;
    fail('请使用空的私密暂存目录。') if -e $path || -l $path;
    open my $fh, '>:encoding(UTF-8)', $path or fail("写入文件失败：$path ($!)");
    print $fh $text or fail('写入移动配置失败。');
    close $fh or fail('保存移动配置失败。');
}

sub url_unescape {
    my ($s) = @_;
    return '' unless defined $s;
    my $bytes = encode_utf8($s);
    $bytes =~ s/%([0-9A-Fa-f]{2})/chr(hex($1))/eg;
    return decode_utf8($bytes, 1);
}

sub url_escape {
    my ($s) = @_;
    return '' unless defined $s;
    my $bytes = encode_utf8($s);
    $bytes =~ s/([^A-Za-z0-9\-_.~])/sprintf("%%%02X", ord($1))/eg;
    return $bytes;
}

sub decode_b64_utf8 {
    my ($b64) = @_;
    $b64 =~ s/\s+//g;
    $b64 =~ tr/-_/+\//;
    my $rem = length($b64) % 4;
    fail("无效的 Base64 内容") if $rem == 1;
    $b64 .= ('=' x (4 - $rem)) if $rem > 0;
    return decode_utf8(decode_base64($b64), 1);
}

sub parse_query {
    my ($q) = @_;
    my %h;
    return \%h unless defined $q && $q ne '';
    $q =~ s/^\?//;
    for my $kv (split /&/, $q) {
        next if $kv eq '';
        my ($k, $v) = split /=/, $kv, 2;
        $h{url_unescape($k)} = defined($v) ? url_unescape($v) : '';
    }
    return \%h;
}

sub convert_uri_to_proxy {
    my ($raw, $idx, $dialer) = @_;
    my $u = trim($raw);
    if ($u =~ /^vmess:\/\/(.+)$/i) {
        my $json_str = decode_b64_utf8(trim($1));
        my $j = eval { JSON::PP->new->decode($json_str) };
        fail("无法解析 vmess JSON（第 $idx 个节点）") unless ref($j) eq 'HASH';
        check_tls_flags($j, $idx);
        my $name = trim($j->{ps} // '') || "chain-vmess-$idx";
        my $srv  = trim($j->{add} // '');
        $srv =~ s/^\[|\]$//g;
        my $port = int($j->{port} // 0);
        my $uuid = trim($j->{id} // '');
        fail("vmess 链接缺少服务器、端口或 UUID（第 $idx 个节点）") unless $srv ne '' && $port > 0 && $uuid ne '';
        my $aid = ($j->{aid} // '') =~ /^\d+$/ ? int($j->{aid}) : 0;
        my $cipher = trim($j->{scy} // '') || 'auto';
        my $tls = (($j->{tls} // '') eq 'tls' || ($j->{tls} // '') eq 'true') ? 1 : 0;
        my $net = lc(trim($j->{net} // 'tcp') || 'tcp');
        my $host_hdr = trim($j->{host} // '');
        my $sni = trim($j->{sni} // '');
        $sni = $host_hdr if $sni eq '' && $tls && $host_hdr ne '' && $host_hdr !~ /,/;

        my @l = (
            "  - name: " . yq($name),
            "    type: vmess",
            "    server: " . yq($srv),
            "    port: $port",
            "    uuid: " . yq($uuid),
            "    alterId: $aid",
            "    cipher: " . yq($cipher),
            "    udp: true",
        );
        if ($tls) {
            push @l, "    tls: true";
            push @l, "    servername: " . yq($sni) if $sni ne '';
            my $fp = trim($j->{fp} // '');
            push @l, "    client-fingerprint: " . yq($fp) if $fp ne '';
            my $alpn = trim($j->{alpn} // '');
            if ($alpn ne '') {
                my @as = map { yq($_) } grep { $_ ne '' } map { trim($_) } split /,/, $alpn;
                push @l, "    alpn: [" . join(', ', @as) . "]" if @as;
            }
        }
        if ($net eq 'ws') {
            my $wsp = trim($j->{path} // '') || '/';
            push @l, "    network: ws", "    ws-opts:", "      path: " . yq($wsp);
            if ($host_hdr ne '') {
                push @l, "      headers:", "        Host: " . yq($host_hdr);
            }
        } elsif ($net eq 'grpc') {
            push @l, "    network: grpc";
            my $gp = trim($j->{path} // '');
            if ($gp ne '') {
                push @l, "    grpc-opts:", "      grpc-service-name: " . yq($gp);
            }
        }
        push @l, "    dialer-proxy: " . yq($dialer) if defined($dialer) && $dialer ne '';
        return { name => $name, yaml => join("\n", @l) };
    }

    if ($u =~ /^ss:\/\/([^#]+)(?:#(.*))?$/i) {
        my $body = trim($1);
        my $frag = defined($2) && trim($2) ne '' ? url_unescape(trim($2)) : "chain-ss-$idx";
        $body =~ s/\?.*$//;
        my ($userinfo, $srv, $port);
        if ($body =~ /^([^@]+)@(\[[^\]]+\]|[^:\/?#]+):(\d+)\/?$/) {
            ($userinfo, $srv, $port) = ($1, $2, int($3));
            $userinfo = ($userinfo !~ /:/) ? decode_b64_utf8($userinfo) : url_unescape($userinfo);
        } else {
            my $dec = decode_b64_utf8($body);
            fail("无法解析 ss 链接（第 $idx 个节点）") unless $dec =~ /^(.+)@(\[[^\]]+\]|[^:\/?#]+):(\d+)\/?$/;
            ($userinfo, $srv, $port) = ($1, $2, int($3));
        }
        $srv =~ s/^\[|\]$//g;
        my ($method, $pass) = split /:/, $userinfo, 2;
        fail("ss 链接缺少加密方式或密码（第 $idx 个节点）") unless defined($method) && defined($pass);
        my @l = (
            "  - name: " . yq($frag),
            "    type: ss",
            "    server: " . yq($srv),
            "    port: $port",
            "    cipher: " . yq($method),
            "    password: " . yq($pass),
            "    udp: true",
        );
        push @l, "    dialer-proxy: " . yq($dialer) if defined($dialer) && $dialer ne '';
        return { name => $frag, yaml => join("\n", @l) };
    }

    if ($u =~ /^(vless|trojan|hysteria2|hy2|socks5|socks):\/\/(?:([^@\/?#]*)@)?(\[[^\]]+\]|[^:?\/#]+):(\d+)\/?(?:\?([^#]*))?(?:#(.*))?$/i) {
        my $scheme = lc($1);
        my $user_raw = $2 // '';
        my $srv = $3;
        $srv =~ s/^\[|\]$//g;
        my $port = int($4);
        my $q = parse_query($5 // '');
        check_tls_flags($q, $idx);
        my $name = (defined($6) && trim($6) ne '') ? url_unescape(trim($6)) : "chain-$scheme-$idx";
        my @l = ("  - name: " . yq($name));

        if ($scheme eq 'socks5' || $scheme eq 'socks') {
            push @l, "    type: socks5", "    server: " . yq($srv), "    port: $port";
            if ($user_raw ne '') {
                if ($user_raw =~ /^([^:]*):(.*)$/) {
                    push @l, "    username: " . yq(url_unescape($1)), "    password: " . yq(url_unescape($2));
                } else {
                    my $dec = eval { decode_b64_utf8($user_raw) } // '';
                    if ($dec =~ /^([^:]+):(.*)$/) {
                        push @l, "    username: " . yq($1), "    password: " . yq($2);
                    }
                }
            }
            push @l, "    tls: true" if ($q->{tls} // '') =~ /^(1|true|tls)$/i;
            push @l, "    udp: true";
        } elsif ($scheme eq 'hysteria2' || $scheme eq 'hy2') {
            push @l, "    type: hysteria2", "    server: " . yq($srv), "    port: $port", "    password: " . yq(url_unescape($user_raw));
            push @l, "    sni: " . yq($q->{sni}) if ($q->{sni} // '') ne '';
            if (($q->{obfs} // '') ne '') {
                push @l, "    obfs: " . yq($q->{obfs});
                push @l, "    obfs-password: " . yq($q->{'obfs-password'}) if ($q->{'obfs-password'} // '') ne '';
            }
        } elsif ($scheme eq 'trojan') {
            push @l, "    type: trojan", "    server: " . yq($srv), "    port: $port", "    password: " . yq(url_unescape($user_raw)), "    udp: true";
            my $sni = ($q->{sni} // '') ne '' ? $q->{sni} : ($q->{peer} // '');
            push @l, "    sni: " . yq($sni) if $sni ne '';
            push @l, "    client-fingerprint: " . yq($q->{fp}) if ($q->{fp} // '') ne '';
            my $net = lc($q->{type} // 'tcp');
            if ($net eq 'ws') {
                my $wsp = ($q->{path} // '') ne '' ? $q->{path} : '/';
                push @l, "    network: ws", "    ws-opts:", "      path: " . yq($wsp);
                push @l, "      headers:", "        Host: " . yq($q->{host}) if ($q->{host} // '') ne '';
            } elsif ($net eq 'grpc') {
                my $gs = ($q->{serviceName} // '') ne '' ? $q->{serviceName} : ($q->{path} // '');
                push @l, "    network: grpc";
                push @l, "    grpc-opts:", "      grpc-service-name: " . yq($gs) if $gs ne '';
            }
        } elsif ($scheme eq 'vless') {
            push @l, "    type: vless", "    server: " . yq($srv), "    port: $port", "    uuid: " . yq(url_unescape($user_raw)), "    udp: true";
            my $sec = lc($q->{security} // '');
            if ($sec eq 'tls' || $sec eq 'reality') {
                push @l, "    tls: true";
                my $sni = ($q->{sni} // '') ne '' ? $q->{sni} : ($q->{peer} // '');
                push @l, "    servername: " . yq($sni) if $sni ne '';
                push @l, "    client-fingerprint: " . yq($q->{fp}) if ($q->{fp} // '') ne '';
                push @l, "    flow: " . yq($q->{flow}) if ($q->{flow} // '') ne '';
                if ($sec eq 'reality' && ($q->{pbk} // '') ne '') {
                    push @l, "    reality-opts:", "      public-key: " . yq($q->{pbk});
                    push @l, "      short-id: " . yq($q->{sid}) if ($q->{sid} // '') ne '';
                }
            }
            my $net = lc($q->{type} // 'tcp');
            if ($net eq 'ws') {
                my $wsp = ($q->{path} // '') ne '' ? $q->{path} : '/';
                push @l, "    network: ws", "    ws-opts:", "      path: " . yq($wsp);
                push @l, "      headers:", "        Host: " . yq($q->{host}) if ($q->{host} // '') ne '';
            } elsif ($net eq 'grpc') {
                my $gs = ($q->{serviceName} // '') ne '' ? $q->{serviceName} : ($q->{path} // '');
                push @l, "    network: grpc";
                push @l, "    grpc-opts:", "      grpc-service-name: " . yq($gs) if $gs ne '';
            }
        }
        push @l, "    dialer-proxy: " . yq($dialer) if defined($dialer) && $dialer ne '';
        return { name => $name, yaml => join("\n", @l) };
    }
    fail("不支持或格式有误的代理节点链接（第 $idx 个节点）（支持 vmess / vless / trojan / ss / hysteria2 / socks5）");
}

sub parse_proxy_item {
    my ($lines_ref, $base_ind) = @_;
    my @norm = map { length($_) >= $base_ind ? substr($_, $base_ind) : do { (my $t = $_) =~ s/^\s+//; $t } } @$lines_ref;
    my $first = $norm[0] // '';
    my %f;
    my $is_flow = ($first =~ /^-\s*\{(.*)\}\s*(?:#.*)?$/) ? 1 : 0;
    if ($is_flow) {
        my $body = $1;
        for my $k (qw(name type server port uuid alterId cipher tls servername sni password username network flow client-fingerprint skip-cert-verify dialer-proxy obfs obfs-password)) {
            my $qk = quotemeta($k);
            if ($body =~ /(?:^|,)\s*$qk:\s*('(?:''|[^'])*'|"(?:\\.|[^"])*"|[^,}\[\]]+)/) {
                $f{$k} = unquote_yaml($1);
            }
        }
        if ($body =~ /ws-opts:\s*\{([^}]*(?:\{[^}]*\}[^}]*)*)\}/) {
            my $wsb = $1;
            $f{ws_path} = unquote_yaml($1) if $wsb =~ /path:\s*('(?:''|[^'])*'|"(?:\\.|[^"])*"|[^,}]+)/;
            $f{ws_host} = unquote_yaml($1) if $wsb =~ /Host:\s*('(?:''|[^'])*'|"(?:\\.|[^"])*"|[^,}]+)/;
        }
        $f{grpc_service} = unquote_yaml($1) if $body =~ /grpc-service-name:\s*('(?:''|[^'])*'|"(?:\\.|[^"])*"|[^,}]+)/;
        $f{pbk} = unquote_yaml($1) if $body =~ /public-key:\s*('(?:''|[^'])*'|"(?:\\.|[^"])*"|[^,}]+)/;
        $f{sid} = unquote_yaml($1) if $body =~ /short-id:\s*('(?:''|[^'])*'|"(?:\\.|[^"])*"|[^,}]+)/;
    } else {
        my $sub_sec = '';
        for my $nl (@norm) {
            if ($nl =~ /^(?:-\s+|  )([a-zA-Z0-9_-]+):\s*(.*)$/) {
                my ($k, $v) = ($1, trim($2));
                if ($v eq '' || $v =~ /^#/) {
                    $sub_sec = $k;
                } else {
                    $sub_sec = '';
                    $f{$k} = unquote_yaml($v);
                }
            } elsif ($sub_sec eq 'ws-opts') {
                $f{ws_path} = unquote_yaml($1) if $nl =~ /^\s{4}path:\s*(.+)$/;
                $f{ws_host} = unquote_yaml($1) if $nl =~ /^\s{6}Host:\s*(.+)$/;
            } elsif ($sub_sec eq 'grpc-opts' && $nl =~ /^\s{4}grpc-service-name:\s*(.+)$/) {
                $f{grpc_service} = unquote_yaml($1);
            } elsif ($sub_sec eq 'reality-opts') {
                $f{pbk} = unquote_yaml($1) if $nl =~ /^\s{4}public-key:\s*(.+)$/;
                $f{sid} = unquote_yaml($1) if $nl =~ /^\s{4}short-id:\s*(.+)$/;
            }
        }
    }
    return { is_flow => $is_flow, norm => \@norm, fields => \%f };
}

sub split_yaml_proxy_items {
    my ($lines_ref) = @_;
    my @items;
    my $ind = -1;
    my @cur;
    for my $l (@$lines_ref) {
        next if $l =~ /^\s*$/ || $l =~ /^\s*#/;
        if ($l =~ /^(\s*)-\s+/) {
            my $this_ind = length($1);
            $ind = $this_ind if $ind < 0;
            if ($this_ind == $ind) {
                push @items, parse_proxy_item(\@cur, $ind) if @cur;
                @cur = ($l);
                next;
            }
        }
        push @cur, $l if @cur;
    }
    push @items, parse_proxy_item(\@cur, $ind) if @cur && $ind >= 0;
    return @items;
}

sub format_proxy_top {
    my ($p, $ov_name, $ov_dialer, $strip_if) = @_;
    my $final_name = (defined($ov_name) && $ov_name ne '') ? $ov_name : ($p->{fields}{name} // '');
    if ($p->{is_flow}) {
        my $line = $p->{norm}[0];
        if (defined($ov_name) && $ov_name ne '') {
            my $qn = yq($final_name);
            $line =~ s/(^-\s*\{\s*|,\s*)name:\s*('(?:''|[^'])*'|"(?:\\.|[^"])*"|[^,}]+)/${1}name: $qn/;
        }
        if ($strip_if) {
            $line =~ s/,\s*interface-name:\s*('(?:''|[^'])*'|"(?:\\.|[^"])*"|[^,}]+)//g;
            $line =~ s/(\{\s*)interface-name:\s*('(?:''|[^'])*'|"(?:\\.|[^"])*"|[^,}]+)\s*,\s*/$1/g;
        }
        if (defined($ov_dialer) && $ov_dialer ne '') {
            my $qd = yq($ov_dialer);
            if ($line =~ /(?:^|\{|,)\s*dialer-proxy:\s*/) {
                $line =~ s/((?:^|\{|,)\s*dialer-proxy:\s*)('(?:''|[^'])*'|"(?:\\.|[^"])*"|[^,}]+)/$1$qd/;
            } else {
                $line =~ s/\}\s*(?:#.*)?$/, dialer-proxy: $qd }/;
            }
        }
        return "  $line";
    } else {
        my @out;
        my $has_d = 0;
        for my $nl (@{$p->{norm}}) {
            next if $strip_if && $nl =~ /^(?:-\s+|  )interface-name:\s*/;
            if (defined($ov_name) && $ov_name ne '' && $nl =~ /^(-\s+|  )name:\s*/) {
                push @out, "  " . $1 . "name: " . yq($final_name);
                next;
            }
            if (defined($ov_dialer) && $ov_dialer ne '' && $nl =~ /^(-\s+|  )dialer-proxy:\s*/) {
                push @out, "  " . $1 . "dialer-proxy: " . yq($ov_dialer);
                $has_d = 1;
                next;
            }
            push @out, "  $nl";
        }
        push @out, "    dialer-proxy: " . yq($ov_dialer) if defined($ov_dialer) && $ov_dialer ne '' && !$has_d;
        return join("\n", @out);
    }
}

sub proxy_fields_to_uri {
    my ($f) = @_;
    my $t    = lc($f->{type} // '');
    my $name = $f->{name} // 'node';
    my $srv  = $f->{server} // '';
    my $port = $f->{port} // '';
    return '' if $srv eq '' || $port eq '';
    my $host_part = ($srv =~ /:/ && $srv !~ /^\[/) ? "[$srv]" : $srv;
    my $frag = url_escape($name);

    if ($t eq 'vmess') {
        my $tls_val = (($f->{tls} // '') =~ /^(true|tls|1)$/i) ? 'tls' : '';
        my $net_val = ($f->{network} // '') ne '' ? $f->{network} : 'tcp';
        my $sni_val = ($f->{servername} // '') ne '' ? $f->{servername} : ($f->{sni} // '');
        my $host_val = ($f->{ws_host} // '') ne '' ? $f->{ws_host} : (($net_val eq 'ws' && $sni_val ne '') ? $sni_val : '');
        my $path_val = ($f->{ws_path} // '') ne '' ? $f->{ws_path} : (($f->{grpc_service} // '') ne '' ? $f->{grpc_service} : ($net_val eq 'ws' ? '/' : ''));
        my %obj = (
            v    => '2',
            ps   => "$name",
            add  => "$srv",
            port => "$port",
            id   => ($f->{uuid} // ''),
            aid  => (($f->{alterId} // '') ne '' ? "$f->{alterId}" : '0'),
            scy  => (($f->{cipher} // '') ne '' ? "$f->{cipher}" : 'auto'),
            net  => "$net_val",
            type => 'none',
            host => "$host_val",
            path => "$path_val",
            tls  => "$tls_val",
            sni  => "$sni_val",
            alpn => '',
            fp   => ($f->{'client-fingerprint'} // ''),
        );
        my $json_bytes = encode_utf8(JSON::PP->new->canonical(1)->encode(\%obj));
        return 'vmess://' . encode_base64($json_bytes, '');
    }
    if ($t eq 'ss') {
        my $raw_auth = ($f->{cipher} // '') . ':' . ($f->{password} // '');
        my $b64 = encode_base64(encode_utf8($raw_auth), '');
        $b64 =~ s/=+$//;
        return "ss://${b64}\@${host_part}:${port}#${frag}";
    }
    if ($t eq 'vless' || $t eq 'trojan' || $t eq 'hysteria2') {
        my $cred = ($t eq 'vless') ? ($f->{uuid} // '') : ($f->{password} // '');
        my @qp;
        my $sni_val = ($f->{servername} // '') ne '' ? $f->{servername} : ($f->{sni} // '');
        if ($t eq 'vless') {
            push @qp, 'encryption=none';
            if (($f->{pbk} // '') ne '') {
                push @qp, 'security=reality', 'pbk=' . url_escape($f->{pbk});
                push @qp, 'sid=' . url_escape($f->{sid}) if ($f->{sid} // '') ne '';
            } elsif (($f->{tls} // '') =~ /^(true|tls|1)$/i) {
                push @qp, 'security=tls';
            }
            push @qp, 'flow=' . url_escape($f->{flow}) if ($f->{flow} // '') ne '';
        }
        push @qp, 'sni=' . url_escape($sni_val) if $sni_val ne '';
        push @qp, 'fp=' . url_escape($f->{'client-fingerprint'}) if ($f->{'client-fingerprint'} // '') ne '';
        if ($t eq 'hysteria2' && ($f->{obfs} // '') ne '') {
            push @qp, 'obfs=' . url_escape($f->{obfs});
            push @qp, 'obfs-password=' . url_escape($f->{'obfs-password'}) if ($f->{'obfs-password'} // '') ne '';
        }
        if (($f->{network} // '') eq 'ws') {
            push @qp, 'type=ws';
            push @qp, 'path=' . url_escape($f->{ws_path}) if ($f->{ws_path} // '') ne '';
            push @qp, 'host=' . url_escape($f->{ws_host}) if ($f->{ws_host} // '') ne '';
        } elsif (($f->{network} // '') eq 'grpc') {
            push @qp, 'type=grpc';
            push @qp, 'serviceName=' . url_escape($f->{grpc_service}) if ($f->{grpc_service} // '') ne '';
        }
        my $qs = @qp ? ('?' . join('&', @qp)) : '';
        return "${t}://" . url_escape($cred) . "\@${host_part}:${port}${qs}#${frag}";
    }
    if ($t eq 'socks5') {
        my $auth = ($f->{username} // '') ne '' ? (url_escape($f->{username}) . ':' . url_escape($f->{password} // '') . '@') : '';
        return "socks5://${auth}${host_part}:${port}#${frag}";
    }
    return '';
}

sub extract_existing_chains {
    my ($prof_path, $target_dialer) = @_;
    return () unless defined($prof_path) && $prof_path ne '' && -f $prof_path;
    my @lines = read_utf8_lines($prof_path);
    my $start = -1;
    for (my $i = 0; $i < scalar(@lines); $i++) {
        if ($lines[$i] =~ /^proxies:\s*(?:#.*)?$/) { $start = $i; last; }
    }
    return () if $start < 0;
    my @sec;
    for (my $i = $start + 1; $i < scalar(@lines); $i++) {
        last if $lines[$i] =~ /^[^\s#-]/;
        push @sec, $lines[$i];
    }
    my @res;
    for my $p (split_yaml_proxy_items(\@sec)) {
        if (($p->{fields}{type} // '') ne 'direct' && ($p->{fields}{'dialer-proxy'} // '') ne '') {
            fail('原链式节点跳过证书校验，请更换节点。') if unsafe_certificate(@{$p->{norm}});
            push @res, {
                name   => $p->{fields}{name},
                dialer => $p->{fields}{'dialer-proxy'},
                yaml   => format_proxy_top($p, '', $target_dialer, 1),
                fields => $p->{fields},
            };
        }
    }
    return @res;
}

my $cmd = shift @ARGV // '';

# 只匹配 DNS 配置中的解析器 URL 片段，节点名称和凭据可能包含相同文字。
my $dns_route = qr{(?<=/dns-query)#DNS(?=['"\s,\]&]|$)};
if ($cmd eq 'check-dns-group') {
    my ($section, $legacy, $reference, $other, $other_ref) = ('', 0, 0, 0, 0);
    for my $l (read_utf8_lines($ARGV[0])) {
        next if $l =~ /^\s*#/;
        if ($l =~ /^([\w-]+):/) { $section = $1; next; }
        if ($section eq 'proxy-groups' && $l =~ /^  -\s+name:\s*(['"]?)(DNS|其他)\1\s*(?:#.*)?$/) {
            if ($2 eq 'DNS') { $legacy = 1; } else { $other = 1; }
        } elsif ($section eq 'dns') {
            $reference = 1 if $l =~ /$dns_route/;
            $other_ref = 1 if $l =~ m{/dns-query#其他(?=['"\s,\]&]|$)};
        }
    }
    print (($reference && !$legacy || $other_ref && !$other) ? 'dangling' : $legacy ? 'legacy' : 'current');
    exit 0;
}

if ($cmd eq 'detect-existing') {
    my ($prof_path) = @ARGV;
    my @chains = extract_existing_chains($prof_path, '链式前置');
    print join('、', map { $_->{name} } @chains);
    exit 0;
}

if ($cmd eq 'filter-proxies') {
    my @section;
    my $inside = 0;
    for my $line (read_utf8_lines($ARGV[0])) {
        if (!$inside) {
            $inside = 1 if $line =~ /^proxies:\s*(?:#.*)?$/;
            next;
        }
        last if $line =~ /^[^\s#-]/;
        push @section, $line;
    }
    my @payload;
    my $removed = 0;
    for my $p (split_yaml_proxy_items(\@section)) {
        if (unsafe_yaml_syntax(@{$p->{norm}})) { $removed++; next; }
        fail('订阅节点格式无法解析，请使用标准节点列表。') unless length($p->{fields}{name} // '') && length($p->{fields}{type} // '');
        push @payload, @{$p->{norm}};
    }
    print STDERR "已过滤 $removed 个含异常 YAML 合并或转义键的节点。\n" if $removed;
    fail('订阅没有可用的节点。') unless @payload;
    print join("\n", @payload), "\n";
    exit 0;
}

if ($cmd eq 'parse-chain-stdin') {
    my ($existing_prof) = @ARGV;
    my $spec = eval { local $/; decode_utf8(scalar(<STDIN>) // '', 1) };
    fail('链式节点输入必须为 UTF-8。') if $@;
    $spec = trim($spec // '');
    exit 0 if $spec eq '' || lc($spec) =~ /^(none|off|no)$/;

    my @res;
    if (lc($spec) eq 'keep') {
        @res = extract_existing_chains($existing_prof, '链式前置');
        fail('指定了 --chain-nodes keep，但已有「组合配置」中没有检测到任何带 dialer-proxy 的链式落地节点。') unless @res;
    } else {
        my $content = ($spec !~ m{://|[\r\n\x00]} && -f $spec) ? join("\n", read_utf8_lines($spec)) : $spec;
        if ($content =~ /^\s*(?:proxies:\s*$|-\s*\{?\s*name:\s*)/m) {
            my @ylines = split /\r?\n/, $content;
            my $pstart = 0;
            for (my $i = 0; $i < scalar(@ylines); $i++) {
                if ($ylines[$i] =~ /^proxies:\s*(?:#.*)?$/) { $pstart = $i + 1; last; }
            }
            my @sec;
            for (my $i = $pstart; $i < scalar(@ylines); $i++) {
                last if $pstart > 0 && $ylines[$i] =~ /^[^\s#-]/;
                push @sec, $ylines[$i];
            }
            my %seen;
            for my $p (split_yaml_proxy_items(\@sec)) {
                next if ($p->{fields}{type} // '') eq 'direct' || ($p->{fields}{name} // '') eq '';
                fail('链式节点禁止跳过证书校验。') if unsafe_certificate(@{$p->{norm}});
                my $nm = $p->{fields}{name};
                my $base = $nm;
                my $n = 2;
                while ($seen{$nm}) { $nm = "$base-$n"; $n++; }
                $seen{$nm} = 1;
                push @res, { name => $nm, yaml => format_proxy_top($p, $nm, '链式前置', 1) };
            }
            fail('提供的节点 YAML 文件中没有解析到有效代理节点。') unless @res;
        } else {
            my @toks = grep { $_ ne '' && $_ !~ /^#/ } map { trim($_) } split /[\r\n,;]+/, $content;
            my %seen;
            my $idx = 1;
            for my $tok (@toks) {
                my $it = eval {
                    local $SIG{__WARN__} = sub { die "invalid node" };
                    convert_uri_to_proxy($tok, $idx, '链式前置');
                };
                fail("第 $idx 个节点的编码或字段无效。") if $@ || !$it;
                $idx++;
                my $nm = $it->{name};
                my $base = $nm;
                my $n = 2;
                while ($seen{$nm}) { $nm = "$base-$n"; $n++; }
                if ($nm ne $it->{name}) {
                    my ($ptmp) = split_yaml_proxy_items([split /\n/, $it->{yaml}]);
                    $it = { name => $nm, yaml => format_proxy_top($ptmp, $nm, '链式前置', 0) };
                }
                $seen{$nm} = 1;
                push @res, $it;
            }
        }
    }
    fail('未解析到可用的链式节点。') unless @res;
    print "NAMES:" . join(', ', map { yq($_->{name}) } @res) . "\n";
    print "PLAIN:" . join('、', map { $_->{name} } @res) . "\n";
    print join("\n", map { $_->{yaml} } @res) . "\n";
    exit 0;
}

if ($cmd eq 'export-mobile') {
    my ($prof_path, $out_dir, $script_name) = @ARGV;
    $script_name ||= 'setup-clash-ai.sh';
    fail('找不到已生成的「组合配置」：请先完整运行一次脚本生成组合配置，再导出移动端配置。') unless defined($prof_path) && -f $prof_path;

    my @lines = read_utf8_lines($prof_path);
    fail('组合配置含无法确认安全的 YAML 合并或转义键，请同步订阅并重新生成。') if unsafe_yaml_syntax(@lines);
    my %sections;
    my $cur_key = '';
    for my $l (@lines) {
        if ($l =~ /^([a-zA-Z0-9_-]+):\s*(?:#.*)?$/) {
            $cur_key = $1;
            $sections{$cur_key} ||= [];
            next;
        }
        if ($cur_key ne '' && ($l !~ /^#/ || $l =~ /^\s+#/)) {
            push @{$sections{$cur_key}}, $l;
        }
    }

    my @flat_proxies;
    my (%used_names, %raw_name, %name_count, %resolved_group);
    my @chained_list;

    if ($sections{proxies}) {
        for my $p (split_yaml_proxy_items($sections{proxies})) {
            next if ($p->{fields}{type} // '') eq 'direct' || ($p->{fields}{name} // '') eq '';
            my $nm = $p->{fields}{name};
            $used_names{$nm} = 1;
            $raw_name{$nm} = $nm;
            $name_count{lc $nm}++;
            push @flat_proxies, format_proxy_top($p, '', '', 1);
            if (($p->{fields}{'dialer-proxy'} // '') ne '') {
                push @chained_list, { name => $nm, dialer => $p->{fields}{'dialer-proxy'}, fields => $p->{fields} };
            }
        }
    }

    my %prov_nodes;
    if ($sections{'proxy-providers'}) {
        my @plines = @{$sections{'proxy-providers'}};
        my $i = 0;
        while ($i < scalar(@plines)) {
            if ($plines[$i] =~ /^  ('[^']+'|"[^"]+"|[^:#\s][^:]*):\s*(?:#.*)?$/) {
                my $pkey = unquote_yaml($1);
                my ($ex_filter, $ex_type, $prefix, $in_pay) = ('', '', '', 0);
                my @pay_lines;
                $i++;
                while ($i < scalar(@plines) && $plines[$i] !~ /^  ('[^']+'|"[^"]+"|[^:#\s][^:]*):\s*(?:#.*)?$/) {
                    my $pl = $plines[$i];
                    if (!$in_pay) {
                        if ($pl =~ /^\s{4}exclude-filter:\s*(.+)$/) { $ex_filter = unquote_yaml($1); }
                        elsif ($pl =~ /^\s{4}exclude-type:\s*(.+)$/) { $ex_type = lc(unquote_yaml($1)); }
                        elsif ($pl =~ /^\s{6}additional-prefix:\s*(.+)$/) { $prefix = unquote_yaml($1); }
                        elsif ($pl =~ /^\s{4}payload:\s*(?:#.*)?$/) { $in_pay = 1; }
                    } else {
                        push @pay_lines, $pl;
                    }
                    $i++;
                }
                my %ex_types = map { trim($_) => 1 } split /\|/, $ex_type;
                my @plist;
                for my $it (split_yaml_proxy_items(\@pay_lines)) {
                    my $raw_name = $it->{fields}{name} // '';
                    $name_count{lc $raw_name}++ if $raw_name ne '';
                    my $ptype = lc($it->{fields}{type} // '');
                    next if $raw_name eq '' || $ptype eq 'direct' || $ex_types{$ptype};
                    next if $ex_filter ne '' && $raw_name =~ /$ex_filter/;
                    my $full = $prefix . $raw_name;
                    my $base = $full;
                    my $dup = 2;
                    while ($used_names{$full}) { $full = "$base $dup"; $dup++; }
                    $used_names{$full} = 1;
                    $raw_name{$full} = $raw_name;
                    push @plist, $full;
                    push @flat_proxies, format_proxy_top($it, $full, '', 1);
                }
                $prov_nodes{$pkey} = \@plist;
                next;
            }
            $i++;
        }
    }
    fail('「组合配置」中没有提取到任何可用代理节点，无法导出。') unless @flat_proxies;

    my %drop_groups = map { $_ => 1 } ('直连', 'Minecraft兜底', '游戏防串流');
    my @groups;
    if ($sections{'proxy-groups'}) {
        my $cur_g;
        my $list_mode = '';
        for my $gl (@{$sections{'proxy-groups'}}) {
            next if $gl =~ /^\s*$/ || $gl =~ /^\s*#/;
            if ($gl =~ /^  -\s+([a-zA-Z0-9_-]+):\s*(.*)$/) {
                push @groups, $cur_g if $cur_g;
                $cur_g = { name => '', type => 'select', proxies => [], use => [], filter => '', exclude_filter => '', url => '', interval => '' };
                $list_mode = '';
                $cur_g->{name} = unquote_yaml($2) if $1 eq 'name';
            } elsif ($cur_g && $gl =~ /^    ([a-zA-Z0-9_-]+):\s*(.*)$/) {
                my ($k, $v) = ($1, trim($2));
                $list_mode = '';
                if ($k eq 'name') { $cur_g->{name} = unquote_yaml($v); }
                elsif ($k eq 'type') { $cur_g->{type} = unquote_yaml($v); $cur_g->{explicit_type} = 1; }
                elsif ($k eq 'filter') { $cur_g->{filter} = unquote_yaml($v); }
                elsif ($k eq 'exclude-filter') { $cur_g->{exclude_filter} = unquote_yaml($v); }
                elsif ($k eq 'url') { $cur_g->{url} = unquote_yaml($v); }
                elsif ($k eq 'interval') { $cur_g->{interval} = unquote_yaml($v); }
                elsif ($k eq 'proxies') {
                    if ($v =~ /^\[/) { push @{$cur_g->{proxies}}, split_flow_list($v); }
                    elsif ($v eq '') { $list_mode = 'proxies'; }
                } elsif ($k eq 'use') {
                    if ($v =~ /^\[/) { push @{$cur_g->{use}}, split_flow_list($v); }
                    elsif ($v eq '') { $list_mode = 'use'; }
                }
            } elsif ($cur_g && $list_mode ne '' && $gl =~ /^      -\s+(.+)$/) {
                push @{$cur_g->{$list_mode}}, unquote_yaml($1);
            }
        }
        push @groups, $cur_g if $cur_g;
    }

    # 仅迁移旧模板的两个默认解析出口。其他自定义引用仍然需要原组。
    my @dns_groups = grep { $_->{name} eq 'DNS' } @groups;
    my $dns_group = $dns_groups[0];
    my $legacy_dns = @dns_groups == 1 && !exists $used_names{DNS} &&
                     $dns_group->{explicit_type} && $dns_group->{type} eq 'select' &&
                     @{$dns_group->{proxies}} == 1 && $dns_group->{proxies}[0] eq '其他' &&
                     @{$dns_group->{use}} && !length($dns_group->{filter}) && !length($dns_group->{exclude_filter}) &&
                     (grep { $_->{name} eq '其他' } @groups);
    if ($legacy_dns) {
        for my $line (@{$sections{dns} // []}) {
            next unless $line =~ /^  (?:nameserver:|  ['"]?rule-set:ai-exclude['"]?:)[ \t]*\[/;
            $line =~ s/$dns_route/#其他/g;
        }
        my $referenced =
            (grep { grep { $_ eq 'DNS' } @{$_->{proxies}} } @groups) ||
            (grep { $_->{dialer} eq 'DNS' } @chained_list) ||
            (grep { /(?:^|[\s,{])dialer-proxy:\s*['"]?DNS['"]?(?=[\s,}]|$)/m } @flat_proxies) ||
            (grep { /#DNS(?=['"\s,\]&]|$)/ } @{$sections{dns} // []}) ||
            (grep { /,\s*DNS(?:,no-resolve)?['"]?\s*(?:#.*)?$/ } @{$sections{rules} // []}) ||
            (grep { /(?:^|[\s,{])proxy:\s*['"]?DNS['"]?(?=[\s,}]|$)/ } @{$sections{'rule-providers'} // []});
        $drop_groups{DNS} = 1 unless $referenced;
    }
    my @mobile_groups;
    my $has_claude_grp = 0;
    my $ad_default_reject = 0;
    for my $g (@groups) {
        next if $drop_groups{$g->{name}};
        $has_claude_grp = 1 if $g->{name} eq 'Claude';
        $ad_default_reject = 1 if $g->{name} eq '广告拦截' && @{$g->{proxies}} && $g->{proxies}[0] eq 'REJECT';
        my @resolved;
        my %seen_p;
        for my $px (@{$g->{proxies}}) {
            my $m = ($px eq '直连') ? 'DIRECT' : $px;
            next if $drop_groups{$m};
            if (!$seen_p{$m}) { $seen_p{$m} = 1; push @resolved, $m; }
        }
        for my $u (@{$g->{use}}) {
            next unless $prov_nodes{$u};
            for my $pn (@{$prov_nodes{$u}}) {
                next if $g->{filter} ne '' && $pn !~ /$g->{filter}/;
                next if $g->{exclude_filter} ne '' && $pn =~ /$g->{exclude_filter}/;
                if (!$seen_p{$pn}) { $seen_p{$pn} = 1; push @resolved, $pn; }
            }
        }
        if ($g->{name} =~ /^(?:Claude|AI|链式前置)$/) {
            @resolved = ('REJECT', grep { $_ ne 'REJECT' } @resolved);
        }
        push @resolved, 'REJECT' unless @resolved;
        $resolved_group{$g->{name}} = [@resolved];
        push @mobile_groups, "  - name: " . yq($g->{name}), "    type: $g->{type}", "    proxies:";
        push @mobile_groups, map { "      - " . yq($_) } @resolved;
        push @mobile_groups, "    url: " . yq($g->{url}) if $g->{url} ne '';
        push @mobile_groups, "    interval: $g->{interval}" if $g->{interval} ne '';
    }

    my @rp_lines;
    for my $l (@{$sections{'rule-providers'} // []}) {
        if ($l =~ /^(\s*proxy:\s*)直连\s*$/) { push @rp_lines, "${1}DIRECT"; }
        else { push @rp_lines, $l; }
    }

    my @clean_rules;
    my %rs_target;
    my $skip_block = '';
    for my $l (@{$sections{rules} // []}) {
        if ($l =~ /^\s*#\s*setup-clash-ai:\s*(intranet|mesh|ipv6-guard)-begin\b/) { $skip_block = $1; next; }
        if ($skip_block ne '') { $skip_block = '' if $l =~ /^\s*#\s*setup-clash-ai:\s*\Q$skip_block\E-end\b/; next; }
        next if $l =~ /^\s*-\s*PROCESS-NAME,/;
        next if $l =~ /,(?:Minecraft兜底|游戏防串流)(?:\s|,|$)/;
        next if $l =~ /^\s*-\s*IP-ASN,/;
        my $cl = $l;
        $cl =~ s/,\(IP-ASN,\d+(?:,no-resolve)?\)//g;
        $cl =~ s/\(IP-ASN,\d+(?:,no-resolve)?\),//g;
        $cl =~ s/,直连(?=\s*(?:,no-resolve)?\s*$)/,DIRECT/;
        if ($cl =~ /^\s*-\s*RULE-SET,([^,\s]+),([^,\s]+)/) {
            $rs_target{$1} = $2;
        }
        push @clean_rules, $cl;
    }

    my @clean_dns;
    $skip_block = '';
    for my $l (@{$sections{dns} // []}) {
        if ($l =~ /^\s*#\s*setup-clash-ai:\s*(intranet|mesh|ipv6-guard)-begin\b/) { $skip_block = $1; next; }
        if ($skip_block ne '') { $skip_block = '' if $l =~ /^\s*#\s*setup-clash-ai:\s*\Q$skip_block\E-end\b/; next; }
        next if $l =~ /^\s*listen:\s*/;
        next if $l =~ /^\s*fake-ip-range6:\s*/;
        my $dl = $l;
        $dl = '  ipv6: false' if $dl =~ /^\s*ipv6:\s*(?:true|false)\s*(?:#.*)?$/;
        if ($legacy_dns && $dl =~ /^\s*# DNS 规则表第 4 条：.*经 DNS 层节点/) {
            $dl =~ s/经 DNS 层节点/经「其他」组/;
        } elsif ($dl !~ /^\s*#/ && $dl =~ /$dns_route/) {
            fail('找不到 DNS 出口对应的策略组，请完整重跑。') unless $dns_group || exists $used_names{DNS};
        }
        $dl =~ s/#直连-备用//g;
        $dl =~ s/#直连-默认//g;
        $dl =~ s/#直连//g;
        if ($dl =~ /^(\s*['"]?(?:rule-set:loyal-private|geosite:private)['"]?:)\s*(.*)$/) {
            my ($key, $value) = ($1, $2);
            fail('无法安全转换私网 DNS，请重新生成组合配置。') unless $value =~ /^\[.*\]\s*(?:#.*)?$/;
            $dl = $key . " ['system']";
        }
        push @clean_dns, $dl;
    }

    my @clean_sniffer;
    $skip_block = '';
    for my $l (@{$sections{sniffer} // []}) {
        if ($l =~ /^\s*#\s*setup-clash-ai:\s*(intranet|mesh|ipv6-guard)-begin\b/) { $skip_block = $1; next; }
        if ($skip_block ne '') { $skip_block = '' if $l =~ /^\s*#\s*setup-clash-ai:\s*\Q$skip_block\E-end\b/; next; }
        push @clean_sniffer, $l;
    }
    my $sniffer_block = @clean_sniffer ? ("sniffer:\n" . join("\n", @clean_sniffer)) : "sniffer:\n  enable: true";
    my $clash_mi_text = join("\n",
        "# Clash Mi / FlClash / Mihomo 移动端专用配置（由 $script_name 从桌面端「组合配置」自动导出）",
        "# 已将所有内联订阅节点扁平化，并剥离桌面双网卡绑定（interface-name）、进程规则与校园网内网 DNS，手机 Wi-Fi / 5G 蜂窝网络通用。",
        "mixed-port: 7890",
        "allow-lan: false",
        "mode: rule",
        "ipv6: false",
        "unified-delay: true",
        "tcp-concurrent: true",
        "profile:",
        "  store-selected: true",
        "  store-fake-ip: true",
        "",
        "proxies:",
        join("\n", @flat_proxies),
        "",
        "proxy-groups:",
        join("\n", @mobile_groups),
        "",
        "rule-providers:",
        join("\n", @rp_lines),
        "",
        "rules:",
        join("\n", @clean_rules),
        "",
        "dns:",
        join("\n", @clean_dns),
        "",
        $sniffer_block,
        ""
    );
    write_utf8_file("$out_dir/ClashMi-Mobile.yaml", $clash_mi_text);

    # Shadowrocket-AI.conf
    my %inline_rp;
    if ($sections{'rule-providers'}) {
        my ($cur_n, $cur_t, $cur_b, $in_p) = ('', '', 'classical', 0);
        for my $l (@{$sections{'rule-providers'}}) {
            if ($l =~ /^  ([a-zA-Z0-9_-]+):\s*(?:#.*)?$/) {
                ($cur_n, $cur_t, $cur_b, $in_p) = ($1, '', 'classical', 0);
                next;
            }
            next if $cur_n eq '';
            if (!$in_p) {
                if ($l =~ /^\s{4}type:\s*(\S+)/) {
                    $cur_t = unquote_yaml($1);
                    $inline_rp{$cur_n} = { behavior => $cur_b, items => [] } if $cur_t eq 'inline';
                } elsif ($l =~ /^\s{4}behavior:\s*(\S+)/) {
                    $cur_b = unquote_yaml($1);
                    $inline_rp{$cur_n}{behavior} = $cur_b if $inline_rp{$cur_n};
                } elsif ($l =~ /^\s{4}payload:\s*(?:#.*)?$/) {
                    $in_p = 1;
                }
            } elsif ($cur_t eq 'inline' && $l =~ /^\s{6,}-\s+(.+)$/) {
                push @{$inline_rp{$cur_n}{items}}, unquote_yaml($1);
            }
        }
    }

    my $claude_target = $has_claude_grp ? 'Claude' : 'AI';
    my $front_grp = (@chained_list && ($chained_list[0]{dialer} // '') ne '') ? $chained_list[0]{dialer} : '链式前置';
    my @sr_groups;
    # Shadowrocket sees the original subscription names, without desktop prefixes.
    # Exclude ambiguous names, including collisions with chain nodes.
    my $add_group = sub {
        my ($group) = @_;
        my @alts;
        for my $full (@{$resolved_group{$group} // []}) {
            next unless exists $raw_name{$full};
            my $name = $raw_name{$full};
            next unless $name_count{lc $name} == 1;
            next if $name =~ /^(?:DIRECT|REJECT|PASS|GLOBAL|AI|Claude|链式前置|其他)$/i;
            my $literal = esc_re($name);
            $literal =~ s/,/\\x2C/g;
            $literal =~ s/#/\\x23/g;
            $literal =~ s/;/\\x3B/g;
            $literal =~ s/=/\\x3D/g;
            push @alts, $literal;
        }
        my $choices = 'REJECT';
        $choices .= ', Claude' if $group eq 'AI' && $has_claude_grp && grep { $_ eq 'Claude' } @{$resolved_group{AI} // []};
        my $filter = @alts ? ', policy-regex-filter=^(' . join('|', @alts) . ')$' : '';
        push @sr_groups, "$group = select, $choices$filter";
    };
    $add_group->('Claude') if $has_claude_grp;
    $add_group->($front_grp) if @chained_list;
    $add_group->('AI');
    $add_group->('其他');
    push @sr_groups, "广告拦截 = select, REJECT, DIRECT" if $ad_default_reject;

    my @sr_rules;
    my %seen_sr;
    my $add_sr = sub {
        my ($r) = @_;
        if (!$seen_sr{$r}) { $seen_sr{$r} = 1; push @sr_rules, $r; }
    };
    my $expand_rp = sub {
        my ($rpn, $tgt) = @_;
        return unless $inline_rp{$rpn};
        my $beh = $inline_rp{$rpn}{behavior};
        for my $it (@{$inline_rp{$rpn}{items}}) {
            next if $it eq '' || $it =~ /^#/;
            if ($beh eq 'domain') {
                if ($it =~ /^\+\.(.+)$/) { $add_sr->("DOMAIN-SUFFIX,$1,$tgt"); }
                elsif ($it =~ /^\.(.+)$/) { $add_sr->("DOMAIN-SUFFIX,$1,$tgt"); }
                else { $add_sr->("DOMAIN,$it,$tgt"); }
            } else {
                my @pts = split /,/, $it;
                if (@pts >= 2) {
                    my ($rt, $rv) = (trim($pts[0]), trim($pts[1]));
                    if ($rt =~ /^(DOMAIN|DOMAIN-SUFFIX|DOMAIN-KEYWORD)$/) { $add_sr->("$rt,$rv,$tgt"); }
                    elsif ($rt =~ /^(IP-CIDR|IP-CIDR6)$/) { $add_sr->("$rt,$rv,$tgt,no-resolve"); }
                }
            }
        }
    };

    push @sr_rules, "# 1. Claude 全链路与 Persona KYC（锁死走 $claude_target，首项 REJECT 防漏）";
    for my $cn ('claude-core', 'claude-only') {
        $expand_rp->($cn, $rs_target{$cn} // $claude_target);
    }
    $add_sr->("RULE-SET,https://raw.githubusercontent.com/blackmatrix7/ios_rule_script/master/rule/Shadowrocket/Anthropic/Anthropic.list,$claude_target");
    $add_sr->("IP-CIDR,160.79.104.0/21,$claude_target,no-resolve");
    $add_sr->("IP-CIDR6,2607:6bc0::/32,$claude_target,no-resolve");

    push @sr_rules, "# 2. Google 全系（Gemini / AI Studio / YouTube / 登录统一走 AI 组，防账号送中与关联）";
    $add_sr->("RULE-SET,https://raw.githubusercontent.com/blackmatrix7/ios_rule_script/master/rule/Shadowrocket/Google/Google.list,AI");
    $add_sr->("RULE-SET,https://raw.githubusercontent.com/blackmatrix7/ios_rule_script/master/rule/Shadowrocket/YouTube/YouTube.list,AI");
    $add_sr->("RULE-SET,https://raw.githubusercontent.com/blackmatrix7/ios_rule_script/master/rule/Shadowrocket/Gemini/Gemini.list,AI");

    push @sr_rules, "# 3. AI 核心清单、海外 KYC 核验与验证码/支付环境";
    for my $an ('ai-core', 'ai-other') {
        $expand_rp->($an, $rs_target{$an} // 'AI');
    }
    $expand_rp->('ai-auth', $rs_target{'ai-auth'} // $claude_target) if $inline_rp{'ai-auth'};

    push @sr_rules, "# 4. 模型仓库与宽泛客服插件分流去「其他」组（防耗尽高倍率 AI 节点流量），其余主流海外 AI 进 AI 组";
    $expand_rp->('ai-exclude', $rs_target{'ai-exclude'} // '其他');
    $add_sr->("RULE-SET,https://raw.githubusercontent.com/blackmatrix7/ios_rule_script/master/rule/Shadowrocket/OpenAI/OpenAI.list,AI");
    for my $ad (qw(openai.com chatgpt.com oaistatic.com oaiusercontent.com perplexity.ai pplx.ai x.ai grok.com mistral.ai poe.com cohere.com groq.com cursor.sh cursor.com midjourney.com elevenlabs.io openrouter.ai together.ai replicate.com)) {
        $add_sr->("DOMAIN-SUFFIX,$ad,AI");
    }

    push @sr_rules, "# 5. 局域网、广告拦截与国内外通用分流（Loyalsoldier Surge/Shadowrocket 规则集）";
    $add_sr->("RULE-SET,https://raw.githubusercontent.com/Loyalsoldier/surge-rules/release/ruleset/private.txt,DIRECT");
    if ($ad_default_reject) {
        $add_sr->("RULE-SET,https://raw.githubusercontent.com/Loyalsoldier/surge-rules/release/ruleset/reject.txt,广告拦截");
    }
    $add_sr->("DOMAIN-SUFFIX,bing.com,其他");
    $add_sr->("RULE-SET,https://raw.githubusercontent.com/Loyalsoldier/surge-rules/release/ruleset/proxy.txt,其他");
    $add_sr->("RULE-SET,https://raw.githubusercontent.com/Loyalsoldier/surge-rules/release/ruleset/direct.txt,DIRECT");
    $add_sr->("LAN,DIRECT,no-resolve");
    $add_sr->("RULE-SET,https://raw.githubusercontent.com/Loyalsoldier/surge-rules/release/ruleset/telegramcidr.txt,其他,no-resolve");
    $add_sr->("RULE-SET,https://raw.githubusercontent.com/Loyalsoldier/surge-rules/release/ruleset/cncidr.txt,DIRECT,no-resolve");
    $add_sr->("GEOIP,CN,DIRECT");
    $add_sr->("FINAL,其他,dns-failed");

    my @sr_hdr = (
        "# Shadowrocket 分流配置（由 $script_name 自动导出）",
        "# DNS 未按 AI 或 Claude 绑定出口，不能保证与桌面端同出口。",
        "# 按订阅原名精确匹配，已排除重名。名称不能验证节点身份，订阅更新后请重新导出。",
        "# 1. 导入订阅并启用本配置，全局路由选「配置」。先确认各组停在 REJECT，包括历史选择。",
    );
    if (@chained_list) {
        push @sr_hdr, "# 2. 导入 Shadowrocket-ChainNodes.txt 的链接。链接不含 Proxy Via 绑定。",
                      "# 3. 逐个打开落地节点 (i)，将「代理通过 (Proxy Via)」设为「$front_grp」并保存。",
                      "# 4. 核实全部绑定后选择前置、落地和其他节点，检查实际出口再使用。";
    } else {
        push @sr_hdr, "# 2. 逐组核实节点身份和证书设置后选择节点，检查实际出口再使用。";
    }

    my $sr_text = join("\n",
        @sr_hdr,
        "",
        "[General]",
        "bypass-system = true",
        "skip-proxy = 192.168.0.0/16, 10.0.0.0/8, 172.16.0.0/12, localhost, *.local, captive.apple.com",
        "tun-excluded-routes = 10.0.0.0/8, 100.64.0.0/10, 127.0.0.0/8, 169.254.0.0/16, 172.16.0.0/12, 192.0.0.0/24, 192.0.2.0/24, 192.88.99.0/24, 192.168.0.0/16, 198.51.100.0/24, 203.0.113.0/24, 224.0.0.0/4, 255.255.255.255/32",
        "dns-server = https://223.5.5.5/dns-query, https://1.12.12.12/dns-query",
        "fallback-dns-server = https://1.1.1.1/dns-query#proxy, https://8.8.8.8/dns-query#proxy",
        "ipv6 = false",
        "prefer-ipv6 = false",
        "dns-direct-system = true",
        "icmp-auto-reply = true",
        "always-reject-url-rewrite = false",
        "private-ip-answer = true",
        "dns-direct-fallback-proxy = false",
        "block-quic = all-proxy",
        "always-real-ip = *.lan, *.local, *.localdomain, *.home.arpa, *.localhost, time.apple.com, *.ntp.org.cn, *.pool.ntp.org, captive.apple.com, detectportal.firefox.com, *.msftconnecttest.com, *.msftncsi.com, stun.*.*, localhost.ptlogin2.qq.com",
        "udp-policy-not-supported-behaviour = REJECT",
        "",
        "[Proxy Group]",
        join("\n", @sr_groups),
        "",
        "[Rule]",
        join("\n", @sr_rules),
        ""
    );
    write_utf8_file("$out_dir/Shadowrocket-AI.conf", $sr_text);

    if (@chained_list) {
        my @ul = (
            "# 私有链式节点凭证，勿公开。",
            @sr_hdr[3..$#sr_hdr],
            "",
        );
        for my $cn (@chained_list) {
            my $u = proxy_fields_to_uri($cn->{fields});
            if ($u ne '') { push @ul, $u; }
            else { push @ul, "# 节点 $cn->{name}（类型 " . ($cn->{fields}{type} // 'unknown') . "）不支持自动转链接，请在 Shadowrocket 手动添加并设「代理通过 → $front_grp」"; }
        }
        write_utf8_file("$out_dir/Shadowrocket-ChainNodes.txt", join("\n", @ul) . "\n");
    }

    print scalar(@chained_list) . " " . ($has_claude_grp ? 1 : 0) . "\n";
    exit 0;
}

fail("未知命令。");
