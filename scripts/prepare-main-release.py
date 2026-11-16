#!/usr/bin/env python3
"""Prepare a bound kense-labs/kense release; --draft is the only GitHub mutation.

--snapshot FILE writes the complete tracked/untracked source identity before a build.
Build with KSTUDIO_SOURCE_SHA256=<snapshot.sha256>; save `_update-contract` as JSON.
--macos-report DMG --app APP records final tool-verified trust and checksums.
Default preparation only writes reviewable files and never uploads to Apple/GitHub.
"""
from __future__ import annotations
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
REPO = "kense-labs/kense"


def digest(path):
    value = hashlib.sha256()
    with Path(path).open("rb") as source:
        for chunk in iter(lambda: source.read(1024 * 1024), b""):
            value.update(chunk)
    return value.hexdigest()


def write(path, value):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(value, ensure_ascii=False, indent=2) + "\n")


def run(args):
    result = subprocess.run(args, capture_output=True, text=True, check=True, timeout=120)
    return result.stdout + result.stderr


def snapshot(path):
    names = subprocess.check_output(["git", "ls-files", "-z", "--cached", "--others", "--exclude-standard"], cwd=ROOT).decode().split("\0")
    files = {}
    for name in sorted(set(filter(None, names))):
        source = ROOT / name
        if source.is_file():
            files[name] = {"sha256": digest(source), "size": source.stat().st_size}
    raw = json.dumps(files, sort_keys=True, separators=(",", ":")).encode()
    value = {"sha256": hashlib.sha256(raw).hexdigest(), "files": files,
             "head": subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT).decode().strip(),
             "dirty": bool(subprocess.check_output(["git", "status", "--porcelain"], cwd=ROOT))}
    write(path, value)
    print(value["sha256"])


def macos_report(dmg, app, notarized):
    dmg, app = Path(dmg).resolve(), Path(app).resolve()
    import plistlib
    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    binary = app / "Contents/MacOS/kstudio"
    arches = run(["lipo", "-archs", str(binary)]).strip().split()
    if len(arches) != 1 or arches[0] not in ("arm64", "x86_64"):
        raise ValueError("a release DMG must contain exactly one supported architecture")
    version = info["CFBundleShortVersionString"]
    if dmg.name != f"kstudio-{version}-macos-{arches[0]}.dmg" or info["CFBundleIdentifier"] != "com.kense.kstudio":
        raise ValueError("DMG name/version/bundle ID mismatch")
    details = run(["codesign", "-dvv", str(app)])
    team = re.search(r"^TeamIdentifier=([A-Z0-9]{10})$", details, re.M)
    trusted = notarized == "1"
    if trusted:
        if not team:
            raise ValueError("no Developer ID team")
        rule = f'=anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = "{team[1]}"'
        for target, kind in [(app, "execute"), (dmg, "open")]:
            run(["codesign", "--verify", "--strict", "--test-requirement", rule, str(target)])
            run(["xcrun", "stapler", "validate", str(target)])
            args = ["spctl", "--assess", "--type", kind, "--verbose=4"]
            if kind == "open":
                args += ["--context", "context:primary-signature"]
            run(args + [str(target)])
        run(["codesign", "--verify", "--deep", "--strict", str(app)])
        compiled = json.loads(run([str(binary), "_update-contract"]))
        if compiled.get("version") != version or compiled.get("source_sha256") != os.environ.get("KSTUDIO_SOURCE_SHA256") or not compiled.get("source_sha256") or compiled.get("native_updater") is not True:
            raise ValueError("trusted executable does not match version/source/updater build identity")
    sha = digest(dmg)
    (dmg.parent / (dmg.name + ".sha256")).write_text(f"{sha}  {dmg.name}\n")
    value = {"name": dmg.name, "version": version, "arch": arches[0], "bundle_id": info["CFBundleIdentifier"],
             "team": team[1] if team else None, "sha256": sha, "binary_sha256": digest(binary),
             "source_sha256": os.environ.get("KSTUDIO_SOURCE_SHA256"),
             "notarized": trusted, "stapled": trusted, "assessment": "accepted" if trusted else "unverified-test-build"}
    write(dmg.parent / (dmg.stem + ".verification.json"), value)


def validate(contract, source, assets):
    errors, catalog = [], {}
    if not isinstance(contract, dict) or not isinstance(source, dict):
        return ["contract and source snapshot must be JSON objects"], catalog
    version = contract.get("version", "")
    if not re.fullmatch(r"(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)", version):
        errors.append("stable semver required")
    if contract.get("repository") != REPO or contract.get("tag") != f"kstudio-v{version}" or contract.get("bundle_id") != "com.kense.kstudio":
        errors.append("product/repository/tag/bundle identity mismatch")
    files = source.get("files", {})
    source_sha = hashlib.sha256(json.dumps(files, sort_keys=True, separators=(",", ":")).encode()).hexdigest()
    if not files or source.get("sha256") != source_sha or contract.get("source_sha256") != source_sha:
        errors.append("compiled source identity does not match complete snapshot")
    expected = contract.get("assets", [])
    if not isinstance(expected, list) or not all(isinstance(name, str) for name in expected):
        expected = []
    slots = ["macos-arm64.dmg", "macos-x86_64.dmg", "linux-aarch64.tar.gz", "linux-x86_64.tar.gz", "windows-x64-setup.exe", "windows-arm64-setup.exe"]
    if len(expected) != 6 or set(expected) != {f"kstudio-{version}-{slot}" for slot in slots}:
        errors.append("six-platform asset contract is incomplete/ambiguous")
    if contract.get("native_updater") is not True or 1 not in contract.get("install_protocols", []):
        errors.append("build does not support native installer/health protocol")
    if contract.get("fixture_build") is True:
        errors.append("private fixture builds cannot be distributed as a formal release")
    optional = [f"kstudio-{version}-linux-{arch}.{suffix}" for arch in ("x86_64", "aarch64") for suffix in ("deb", "rpm", "pkg.tar.zst", "AppImage")]
    optional += [f"kstudio-{version}-windows-{arch}.zip" for arch in ("x64", "arm64")]
    expected = list(expected) + [name for name in optional if (assets / name).exists()]
    manifest = assets / "SHA256SUMS.txt"
    sums = {}
    if manifest.is_file():
        for line in manifest.read_text().splitlines():
            parts = line.split()
            if len(parts) != 2 or not re.fullmatch(r"[0-9a-f]{64}", parts[0]) or parts[1] in sums:
                errors.append("invalid or duplicated checksum entry")
            else:
                sums[parts[1]] = parts[0]
    for name in expected:
        if Path(name).name != name or not name.startswith(f"kstudio-{version}-"):
            errors.append(f"invalid release asset: {name}")
            continue
        path = assets / name
        if not path.is_file() or path.is_symlink() or path.stat().st_size == 0:
            errors.append(f"missing asset: {name}")
            continue
        sha = digest(path)
        if sums.get(name) != sha:
            errors.append(f"checksum missing or stale: {name}")
        trusted = False
        if name.endswith(".dmg"):
            report = assets / (path.stem + ".verification.json")
            try:
                record = json.loads(report.read_text()) if report.is_file() else {}
            except ValueError:
                record = {}
            if not isinstance(record, dict):
                record = {}
            trusted = all(record.get(key) == value for key, value in {
                "name": name, "version": version, "sha256": sha, "bundle_id": "com.kense.kstudio", "source_sha256": source_sha,
                "notarized": True, "stapled": True, "assessment": "accepted"}.items()) and bool(re.fullmatch(r"[A-Z0-9]{10}", record.get("team") or ""))
            if not trusted:
                errors.append(f"missing valid notarization/final digest report: {name}")
        catalog[name] = {"sha256": sha, "bytes": path.stat().st_size, "macos_auto_installable": trusted}
    return errors, catalog


def self_test():
    import importlib.util
    spec = importlib.util.spec_from_file_location("notary_result", ROOT / "scripts/notary-result.py")
    notary = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(notary)
    identifier = "12345678-1234-1234-1234-123456789abc"
    assert notary.result(json.dumps({"id": identifier, "status": "Accepted"}, indent=2)) == ("Accepted", identifier)
    assert notary.result(json.dumps({"status": "Invalid", "id": identifier}))[0] == "Invalid"
    for raw in ["", "[]", '{"status":"Accepted"}', '{"status":"Accepted","id":"bad"}', '{"status":"Unknown","id":"' + identifier + '"}']:
        try:
            notary.result(raw)
        except (ValueError, KeyError, TypeError):
            pass
        else:
            raise AssertionError(raw)
    with tempfile.TemporaryDirectory(prefix="kstudio-release-contract-") as tmp:
        assets = Path(tmp)
        files = {"src/example": {"sha256": "a" * 64, "size": 1}}
        sha = hashlib.sha256(json.dumps(files, sort_keys=True, separators=(",", ":")).encode()).hexdigest()
        source = {"files": files, "sha256": sha}
        names = [f"kstudio-0.2.3-{suffix}" for suffix in ["macos-arm64.dmg", "macos-x86_64.dmg", "linux-aarch64.tar.gz", "linux-x86_64.tar.gz", "windows-x64-setup.exe", "windows-arm64-setup.exe"]]
        contract = {"version": "0.2.3", "repository": REPO, "tag": "kstudio-v0.2.3", "bundle_id": "com.kense.kstudio", "assets": names, "source_sha256": sha, "native_updater": True, "install_protocols": [1]}
        for name in names:
            (assets / name).write_bytes(b"synthetic contract fixture; not a trusted app")
            if name.endswith(".dmg"):
                write(assets / (Path(name).stem + ".verification.json"), {"name": name, "version": "0.2.3", "sha256": digest(assets / name), "bundle_id": "com.kense.kstudio", "source_sha256": sha, "notarized": True, "stapled": True, "assessment": "accepted", "team": "ABCDEFGHIJ"})
        (assets / "SHA256SUMS.txt").write_text("".join(f"{digest(assets / name)}  {name}\n" for name in names))
        assert not validate(contract, source, assets)[0]
        for key, value in [("tag", "v0.2.3"), ("version", "0.02.3"), ("source_sha256", "wrong"), ("assets", names[:-1])]:
            assert validate(dict(contract, **{key: value}), source, assets)[0], key
        (assets / names[0]).write_bytes(b"changed after signing")
        assert validate(contract, source, assets)[0]
        (assets / names[1]).unlink()
        assert any("missing asset" in e for e in validate(contract, source, assets)[0])
    print("PASS release contract positive/negative fixtures and pretty/malformed/rejected notary JSON; no platform trust claimed")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--snapshot", type=Path)
    parser.add_argument("--contract", type=Path)
    parser.add_argument("--assets", type=Path, default=ROOT / "dist")
    parser.add_argument("--out", type=Path, default=ROOT / "dist/main-release")
    parser.add_argument("--macos-report", type=Path)
    parser.add_argument("--app", type=Path)
    parser.add_argument("--notarized", choices=["0", "1"], default="0")
    parser.add_argument("--draft", action="store_true", help="explicitly create a draft on kense-labs/kense, never Latest")
    parser.add_argument("--self-test", action="store_true")
    args = parser.parse_args()
    if args.self_test:
        self_test()
        return 0
    if args.macos_report:
        if not args.app:
            parser.error("--macos-report needs --app")
        macos_report(args.macos_report, args.app, args.notarized)
        return 0
    if args.snapshot and not args.contract:
        snapshot(args.snapshot)
        return 0
    if not args.snapshot or not args.contract:
        parser.error("preparation needs --snapshot and --contract")
    contract, source = {}, {}
    try:
        contract, source = json.loads(args.contract.read_text()), json.loads(args.snapshot.read_text())
        errors, catalog = validate(contract, source, args.assets)
    except (ValueError, KeyError, TypeError, OSError) as error:
        errors, catalog = [f"cannot verify release inputs: {error}"], {}
    if not isinstance(contract, dict):
        contract = {}
    if not isinstance(source, dict):
        source = {}
    args.out.mkdir(parents=True, exist_ok=True)
    report = {"repository": REPO, "tag": contract.get("tag"), "latest": False, "draft": True,
              "ready": not errors, "issues": errors, "assets": catalog, "source": source, "contract": contract}
    write(args.out / "preparation.json", report)
    notes = args.out / "RELEASE-NOTES.md"
    notes.write_text(f"KStudio {contract.get('version')}\n\n首次带安装器的版本需要手动下载安装；已安装此版本后，后续更新才可在应用内下载、校验并安装重启。\n\nmacOS 只接受同团队 Developer ID 签名、完整性和系统信任校验通过的正式包。Homebrew/AUR 请通过原渠道更新。\n\n构建源码 SHA256：{source.get('sha256')}。HEAD：{source.get('head')}；包含未提交改动：{source.get('dirty')}。精确源码文件清单见 preparation.json，HEAD 单独不代表构建源码。\n")
    for error in errors:
        print(f"BLOCKED {error}", file=sys.stderr)
    if errors:
        return 1
    if args.draft:
        command = ["gh", "release", "create", contract["tag"], "--repo", REPO, "--verify-tag", "--draft", "--latest=false", "--title", f"KStudio {contract['version']}", "--notes-file", str(notes)]
        command += [str(args.assets / name) for name in catalog] + [str(args.assets / "SHA256SUMS.txt"), str(args.out / "preparation.json")]
        subprocess.run(command, check=True, timeout=600)
    print(f"Prepared {args.out / 'preparation.json'}; GitHub mutation: {args.draft}")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (ValueError, KeyError, OSError, subprocess.SubprocessError) as error:
        sys.exit(f"release preparation failed: {error}")
