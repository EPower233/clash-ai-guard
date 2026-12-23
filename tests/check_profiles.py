"""Read-only checks for the synthetic profiles and exports generated in CI."""

import argparse
from pathlib import Path
import re

import yaml


CHAIN = "test-chain-01"
ALLOWED = "新加坡 GPT 01"
PREFIX = "[测试机场] "


def read_yaml(path):
    return yaml.safe_load(path.read_text(encoding="utf-8-sig"))


def check_dns(
    profile, path, chain, safe_direct, *,
    intranet_domains=(), lan_dns="", mesh_vpn=(), mesh_cidrs=(), mesh_domains=(),
    safe_direct_scope="all", is_export=False,
):
    dns = profile["dns"]
    policy = dns["nameserver-policy"]
    names = {group["name"] for group in profile["proxy-groups"]}
    assert "DNS" not in names and "#DNS" not in str(dns), path
    assert dns["enable"] is True and dns["direct-nameserver-follow-policy"] is True, path

    direct = ["https://223.5.5.5/dns-query", "https://1.12.12.12/dns-query"]
    assert dns["direct-nameserver"] == direct, path
    expected_private = ["system"] if (is_export or not lan_dns) else [lan_dns]
    for key in ("rule-set:loyal-private", "geosite:private"):
        assert policy[key] == expected_private, (path, key, policy[key])

    fake_ip_filter = dns.get("fake-ip-filter", [])
    skip_domain = profile.get("sniffer", {}).get("skip-domain", [])
    expected_intranet_dns = [f"{lan_dns}#DIRECT"] if lan_dns else ["system"]
    for dom in intranet_domains:
        key = f"+.{dom}"
        rule = f"DOMAIN-SUFFIX,{dom},DIRECT"
        if is_export:
            assert rule not in profile["rules"], (path, rule)
            assert key not in fake_ip_filter, (path, key)
            assert key not in policy, (path, key)
            assert key not in skip_domain, (path, key)
        else:
            assert rule in profile["rules"], (path, rule)
            assert key in fake_ip_filter, (path, key)
            assert policy.get(key) == expected_intranet_dns, (path, key, policy.get(key))
            assert key in skip_domain, (path, key)
    if is_export and lan_dns:
        assert lan_dns not in str(dns), (path, lan_dns)

    expected_mesh_cidrs = list(mesh_cidrs)
    expected_mesh_direct_doms = list(mesh_domains)
    expected_mesh_sys_doms = []
    if "easytier" in mesh_vpn:
        expected_mesh_cidrs.append("10.126.126.0/24")
        expected_mesh_direct_doms.extend(["easytier.cn", "easytier.top"])
    if "tailscale" in mesh_vpn:
        expected_mesh_cidrs.append("100.64.0.0/10")
        expected_mesh_sys_doms.append("ts.net")
    for cidr in expected_mesh_cidrs:
        rule = f"IP-CIDR,{cidr},DIRECT,no-resolve"
        if is_export:
            assert rule not in profile["rules"], (path, rule)
        else:
            assert rule in profile["rules"], (path, rule)
            if not safe_direct:
                assert profile["rules"].index(rule) < profile["rules"].index("RULE-SET,loyal-lancidr,DIRECT,no-resolve"), (path, rule)
    for dom in expected_mesh_direct_doms:
        key = f"+.{dom}"
        rule = f"DOMAIN-SUFFIX,{dom},DIRECT"
        if is_export:
            assert rule not in profile["rules"], (path, rule)
            assert key not in fake_ip_filter, (path, key)
            assert key not in policy, (path, key)
            assert key not in skip_domain, (path, key)
        else:
            assert rule in profile["rules"], (path, rule)
            assert key in fake_ip_filter, (path, key)
            assert policy.get(key) == direct, (path, key, policy.get(key))
            assert key in skip_domain, (path, key)
    for dom in expected_mesh_sys_doms:
        key = f"+.{dom}"
        rule = f"DOMAIN-SUFFIX,{dom},DIRECT"
        if is_export:
            assert rule not in profile["rules"], (path, rule)
            assert key not in fake_ip_filter, (path, key)
            assert key not in policy, (path, key)
            assert key not in skip_domain, (path, key)
        else:
            assert rule in profile["rules"], (path, rule)
            assert key in fake_ip_filter, (path, key)
            assert policy.get(key) == ["system"], (path, key, policy.get(key))
            assert key in skip_domain, (path, key)

    ai = (
        "geosite:google", "geosite:youtube", "geosite:google-cn", "geosite:googlefcm",
        "geosite:google-gemini", "geosite:google-deepmind", "rule-set:ai-core",
        "rule-set:ai-list", "geosite:category-ai-!cn",
    )
    claude = ("rule-set:claude-core", "geosite:anthropic")
    if safe_direct:
        assert dns["nameserver"] == direct, path
        for key in claude:
            assert policy[key] == "rcode://refused", (path, key)
        if safe_direct_scope == "claude-only":
            assert "rule-set:ai-exclude" not in policy, path
            for key in ai:
                assert key not in policy, (path, key)
        else:
            assert policy["rule-set:ai-exclude"] == direct, path
            for key in ai:
                assert policy[key] == "rcode://refused", (path, key)
        return

    def via(group):
        assert group in names, (path, group)
        return [f"https://{ip}/dns-query#{group}" for ip in ("1.1.1.1", "8.8.8.8")]

    assert dns["nameserver"] == policy["rule-set:ai-exclude"] == via("其他"), path
    cn_rules = [r for r in profile["rules"] if r.startswith("RULE-SET,loyal-cncidr,")]
    assert len(cn_rules) == 1 and cn_rules[0].endswith(",no-resolve"), (path, cn_rules)
    assert dns["proxy-server-nameserver"] == direct, path
    for key in ("rule-set:loyal-direct", "+.leigod.com", "+.nn.com", "+.uu.163.com"):
        assert policy[key] == direct, (path, key)
    for key in ai:
        assert policy[key] == via("AI"), (path, key)
    for key in claude + ("rule-set:ai-auth",):
        assert policy[key] == via("Claude" if chain else "AI"), (path, key)


def check_profile(
    path, ads, chain, *,
    safe_direct=False, safe_direct_scope="all", ipv6_mode="off",
    intranet_domains=(), lan_dns="", mesh_vpn=(), mesh_cidrs=(), mesh_domains=(), is_export=False,
):
    profile = read_yaml(path)
    assert profile.get("tcp-concurrent") is True, path
    expected_ipv6 = (ipv6_mode == "guard") and not is_export
    assert profile["ipv6"] is expected_ipv6, (path, profile["ipv6"], expected_ipv6)
    assert profile["dns"]["ipv6"] is expected_ipv6, (path, profile["dns"]["ipv6"], expected_ipv6)
    ipv6_guard_pre = (
        "IP-CIDR6,::1/128,DIRECT,no-resolve",
        "IP-CIDR6,fe80::/10,DIRECT,no-resolve",
        "IP-CIDR6,fd00::/8,DIRECT,no-resolve",
        "IP-CIDR6,ff00::/8,DIRECT,no-resolve",
        "IP-CIDR6,64:ff9b::/96,REJECT,no-resolve",
        "IP-CIDR6,64:ff9b:1::/48,REJECT,no-resolve",
    )
    if expected_ipv6:
        assert profile["dns"].get("fake-ip-range6") == "2001:2::/64", (path, profile["dns"].get("fake-ip-range6"))
        rules = profile["rules"]
        pre_indices = [rules.index(r) for r in ipv6_guard_pre]
        assert pre_indices == sorted(pre_indices), (path, pre_indices)
        assert pre_indices[-1] < rules.index("RULE-SET,loyal-private,DIRECT"), (path, pre_indices)
        if "easytier" in mesh_vpn:
            assert rules.index("PROCESS-NAME,easytier-core.exe,DIRECT") < pre_indices[0], path
        for dom in intranet_domains:
            assert rules.index(f"DOMAIN-SUFFIX,{dom},DIRECT") < pre_indices[0], (path, dom)
        idx_v6_reject = rules.index("IP-CIDR6,::/0,REJECT,no-resolve")
        if safe_direct:
            idx_cn = rules.index("GEOIP,CN,DIRECT,no-resolve")
            assert rules.index("RULE-SET,loyal-private,DIRECT") < idx_cn < idx_v6_reject < rules.index("MATCH,DIRECT"), (path, idx_cn, idx_v6_reject)
        else:
            idx_cn = rules.index("RULE-SET,loyal-cncidr,DIRECT,no-resolve")
            assert idx_cn < idx_v6_reject < rules.index("MATCH,其他"), (path, idx_cn, idx_v6_reject)
    else:
        assert "fake-ip-range6" not in profile["dns"], path
        assert "IP-CIDR6,::/0,REJECT,no-resolve" not in profile["rules"], path
        assert "IP-CIDR6,64:ff9b::/96,REJECT,no-resolve" not in profile["rules"], path
    check_dns(
        profile, path, chain, safe_direct,
        intranet_domains=intranet_domains, lan_dns=lan_dns,
        mesh_vpn=mesh_vpn, mesh_cidrs=mesh_cidrs, mesh_domains=mesh_domains,
        safe_direct_scope=safe_direct_scope, is_export=is_export,
    )

    providers = profile["rule-providers"]
    assert "loyal-private" in providers, path
    assert ("loyal-reject" in providers) == ads, path
    assert any(r.startswith("RULE-SET,loyal-reject,") for r in profile["rules"]) == ads, path
    if safe_direct:
        assert "claude-core" in providers, path
        if safe_direct_scope == "claude-only":
            for p_name in ("ai-core", "ai-exclude", "ai-list"):
                assert p_name not in providers, (path, p_name)
            for r in (
                "RULE-SET,claude-core,REJECT",
                "GEOSITE,anthropic,REJECT",
                "IP-CIDR,160.79.104.0/21,REJECT,no-resolve",
                "IP-CIDR6,2607:6bc0::/32,REJECT,no-resolve",
                "IP-ASN,399358,REJECT,no-resolve",
            ):
                assert r in profile["rules"], (path, r)
            for r in ("GEOSITE,google,REJECT", "RULE-SET,ai-core,REJECT", "RULE-SET,ai-list,REJECT"):
                assert r not in profile["rules"], (path, r)
        else:
            for p_name in ("ai-core", "ai-exclude", "ai-list"):
                assert p_name in providers, (path, p_name)
            assert "GEOSITE,google,REJECT" in profile["rules"], path
            assert "RULE-SET,ai-core,REJECT" in profile["rules"], path

    groups = {g["name"]: g["proxies"] for g in profile["proxy-groups"] if "proxies" in g}
    if safe_direct:
        assert groups["GLOBAL"] == ["REJECT"], path
    if chain:
        assert groups["Claude"] == ["REJECT", CHAIN], path
        assert groups["链式前置"][0] == "REJECT", path
        node = next(n for n in profile["proxies"] if n["name"] == CHAIN)
        assert node["dialer-proxy"] == "链式前置", path
        assert node["uuid"] == "00000000-0000-0000-0000-000000000000", path
        assert "RULE-SET,claude-core,Claude" in profile["rules"], path
    else:
        assert "Claude" not in groups and "链式前置" not in groups, path
        assert CHAIN not in path.read_text(encoding="utf-8"), path
        assert not any(n.get("dialer-proxy") for n in profile.get("proxies", [])), path
    return groups


def check_export(directory, ads, chain, *, ipv6_mode="off", intranet_domains=(), lan_dns="", mesh_vpn=(), mesh_cidrs=(), mesh_domains=()):
    groups = check_profile(
        directory / "ClashMi-Mobile.yaml", ads, chain,
        ipv6_mode=ipv6_mode,
        intranet_domains=intranet_domains, lan_dns=lan_dns,
        mesh_vpn=mesh_vpn, mesh_cidrs=mesh_cidrs, mesh_domains=mesh_domains, is_export=True,
    )
    allowed = {name.removeprefix(PREFIX) for name in groups["AI"] if name.startswith(PREFIX)}
    assert allowed == {ALLOWED}, allowed
    assert PREFIX + "日本 01" in groups["其他"], "missing negative control"

    sr = (directory / "Shadowrocket-AI.conf").read_text(encoding="utf-8-sig")
    links = directory / "Shadowrocket-ChainNodes.txt"
    if chain:
        assert re.search(r"^Claude = select, REJECT,", sr, re.M)
        assert re.search(r"^vmess://\S+", links.read_text(encoding="utf-8-sig"), re.M)
    else:
        assert not links.exists(), "stale Shadowrocket chain credentials"
        assert CHAIN not in sr
    match = re.search(r"^AI = select, .*?policy-regex-filter=(.+)$", sr, re.M)
    assert match, "missing Shadowrocket AI allowlist"
    pattern = re.compile(match.group(1))
    # Use search so an accidentally unanchored pattern fails on partial matches.
    candidates = [ALLOWED, "日本 01", "香港 01", "未知 GPT", "x" + ALLOWED, ALLOWED + " extra"]
    assert {name for name in candidates if pattern.search(name)} == allowed, pattern


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("sandbox", type=Path)
    parser.add_argument("--chain", action="store_true")
    parser.add_argument("--ads", action="store_true")
    parser.add_argument("--export", type=Path)
    parser.add_argument("--intranet-domains", default="")
    parser.add_argument("--lan-dns", default="")
    parser.add_argument("--mesh-vpn", default="")
    parser.add_argument("--mesh-cidrs", default="")
    parser.add_argument("--mesh-domains", default="")
    parser.add_argument("--ipv6-mode", choices=("off", "guard"), default="off")
    parser.add_argument("--safe-direct-scope", choices=("all", "claude-only"), default="all")
    args = parser.parse_args()
    intranet = tuple(d.strip().lower().lstrip("+*.") for d in re.split(r"[,;\s]+", args.intranet_domains) if d.strip())
    mesh_vpn_raw = [m.strip().lower() for m in re.split(r"[,;\s]+", args.mesh_vpn) if m.strip()]
    mesh_vpn = ("easytier", "tailscale", "zerotier") if "all" in mesh_vpn_raw else tuple(mesh_vpn_raw)
    mesh_cidrs = tuple(c.strip() for c in re.split(r"[,;\s]+", args.mesh_cidrs) if c.strip())
    mesh_domains = tuple(d.strip().lower().lstrip("+*.") for d in re.split(r"[,;\s]+", args.mesh_domains) if d.strip())
    index = read_yaml(args.sandbox / "profiles.yaml")
    profiles = {i["name"]: args.sandbox / "profiles" / i["file"] for i in index["items"]}
    check_profile(
        profiles["组合配置"], args.ads, args.chain,
        ipv6_mode=args.ipv6_mode,
        intranet_domains=intranet, lan_dns=args.lan_dns,
        mesh_vpn=mesh_vpn, mesh_cidrs=mesh_cidrs, mesh_domains=mesh_domains,
    )
    check_profile(
        profiles["安全直连"], args.ads, False, safe_direct=True,
        safe_direct_scope=args.safe_direct_scope, ipv6_mode=args.ipv6_mode,
        intranet_domains=intranet, lan_dns=args.lan_dns,
        mesh_vpn=mesh_vpn, mesh_cidrs=mesh_cidrs, mesh_domains=mesh_domains,
    )
    if args.export:
        check_export(
            args.export, args.ads, args.chain,
            ipv6_mode=args.ipv6_mode,
            intranet_domains=intranet, lan_dns=args.lan_dns,
            mesh_vpn=mesh_vpn, mesh_cidrs=mesh_cidrs, mesh_domains=mesh_domains,
        )


if __name__ == "__main__":
    main()
