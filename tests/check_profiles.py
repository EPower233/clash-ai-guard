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


def check_dns(profile, path, chain, safe_direct):
    dns = profile["dns"]
    policy = dns["nameserver-policy"]
    names = {group["name"] for group in profile["proxy-groups"]}
    assert "DNS" not in names and "#DNS" not in str(dns), path
    assert dns["enable"] is True and dns["direct-nameserver-follow-policy"] is True, path

    # CI uses a single interface and no custom LAN resolver.
    direct = ["https://223.5.5.5/dns-query", "https://1.12.12.12/dns-query"]
    assert dns["direct-nameserver"] == direct, path
    for key in ("rule-set:loyal-private", "geosite:private"):
        assert policy[key] == ["system"], (path, key, policy[key])

    ai = (
        "geosite:google", "geosite:youtube", "geosite:google-cn", "geosite:googlefcm",
        "geosite:google-gemini", "geosite:google-deepmind", "rule-set:ai-core",
        "rule-set:ai-list", "geosite:category-ai-!cn",
    )
    claude = ("rule-set:claude-core", "geosite:anthropic")
    if safe_direct:
        assert dns["nameserver"] == policy["rule-set:ai-exclude"] == direct, path
        for key in ai + claude:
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


def check_profile(path, ads, chain, *, safe_direct=False):
    profile = read_yaml(path)
    check_dns(profile, path, chain, safe_direct)

    providers = profile["rule-providers"]
    assert "loyal-private" in providers, path
    assert ("loyal-reject" in providers) == ads, path
    assert any(r.startswith("RULE-SET,loyal-reject,") for r in profile["rules"]) == ads, path

    groups = {g["name"]: g["proxies"] for g in profile["proxy-groups"] if "proxies" in g}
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


def check_export(directory, ads, chain):
    groups = check_profile(directory / "ClashMi-Mobile.yaml", ads, chain)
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
    args = parser.parse_args()
    index = read_yaml(args.sandbox / "profiles.yaml")
    profiles = {i["name"]: args.sandbox / "profiles" / i["file"] for i in index["items"]}
    check_profile(profiles["组合配置"], args.ads, args.chain)
    check_profile(profiles["安全直连"], args.ads, False, safe_direct=True)
    if args.export:
        check_export(args.export, args.ads, args.chain)


if __name__ == "__main__":
    main()
