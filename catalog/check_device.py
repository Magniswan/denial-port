"""Check a board's complete compatible list against local protocol-v1 recipes."""
import argparse

from profile_catalog import load_catalog, release_header
from server import resolve


def check_device(profiles, apps, arch, kernel, compatible, expected=None, kernel_build=None):
    query = {"protocol": ["1"], "arch": [arch], "kernel": [kernel], "compatible": compatible}
    entries = [{"block": release_header(p, apps)} for p in profiles.values()]
    status, result = resolve(entries, query)
    if status != 200:
        matches = [e["block"]["profile"] for e in entries if resolve([e], query)[0] == 200]
        if matches:
            raise ValueError("多个 profile 同时命中：" + ", ".join(matches))
        raise ValueError("本地目录无匹配，请核对架构、完整内核版本和板级 compatible")
    name = result["block"]["profile"]
    if expected is not None and name != expected:
        raise ValueError(f"预期 {expected}，实际命中 {name}")
    required = profiles[name].get("kernelBuild")
    if required and kernel_build is not None and required != kernel_build:
        raise ValueError(f"{name} 内核构建号不匹配，需要 {required}")
    return profiles[name]


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("arch", help="uname -m")
    parser.add_argument("kernel", help="uname -r")
    parser.add_argument("compatible", nargs="+", help="one argument per device-tree compatible string")
    parser.add_argument("--expect", help="fail if a different profile matches")
    parser.add_argument("--kernel-build", help="exact uname -v for the launcher's firmware check")
    args = parser.parse_args()
    try:
        profile = check_device(*load_catalog(), args.arch, args.kernel, args.compatible, args.expect, args.kernel_build)
    except ValueError as error:
        parser.error(str(error))
    print(f"本地目录唯一匹配 {profile['profile']}  launcherAbi={profile['launcherAbi']}  "
          f"version={profile['version']}")
    if profile.get("kernelBuild") and args.kernel_build is None:
        print(f"未核对内核构建号，启动需要 {profile['kernelBuild']}")
