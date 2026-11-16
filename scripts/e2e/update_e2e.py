#!/usr/bin/env python3
"""End-to-end test of the KStudio update check against a local mock GitHub API.

    python3 scripts/e2e/update_e2e.py
    python3 scripts/e2e/update_e2e.py --bin target/debug/kstudio
    python3 scripts/e2e/update_e2e.py --live

A local mock stands in for https://api.github.com/repos/kense-labs/kense/releases.
Debug builds accept KSTUDIO_UPDATE_URL (localhost only) and KSTUDIO_UPDATE_CACHE,
so the *real* CLI binary is driven through the whole chain: HTTP response ->
release picking -> version compare -> install-method asset match -> CLI output.
Release builds ignore both variables; that is asserted by check-update-wiring.py.

--live skips the mock and asks the real kense-labs/kense API once. It needs
network access and shares GitHub's unauthenticated 60 requests/hour limit, so it
is opt-in and not part of CI.

Only the standard library is used, and no user config is touched: every case
gets its own temporary cache file. Exit code is non-zero if any case fails.
"""

from __future__ import annotations

import argparse
import json
import os
import platform
import re
import subprocess
import sys
import tempfile
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
ETAG = '"kstudio-e2e-etag"'
TTL = 12 * 3600
STALE = 7 * 24 * 3600


def current_version() -> str:
    match = re.search(r'^version = "([^"]+)"', (ROOT / "Cargo.toml").read_text(), re.M)
    assert match, "Cargo.toml has no version"
    return match.group(1)


CUR = current_version()
# Keep the offered release newer when Cargo.toml is bumped.
major, minor, patch = map(int, CUR.split("."))
NEW = f"{major}.{minor}.{patch + 1}"


def asset(name: str) -> dict:
    return {
        "name": name,
        "size": 1234,
        "browser_download_url": (
            "https://github.com/kense-labs/kense/releases/download/"
            f"kstudio-v{NEW}/{name}"
        ),
    }


def release(tag: str, names=(), draft=False, prerelease=False) -> dict:
    return {
        "tag_name": tag,
        "draft": draft,
        "prerelease": prerelease,
        "html_url": f"https://github.com/kense-labs/kense/releases/tag/{tag}",
        "assets": [asset(n) for n in names],
    }


def all_assets() -> list:
    return [
        "SHA256SUMS.txt",
        f"kstudio-{NEW}-macos-arm64.dmg",
        f"kstudio-{NEW}-macos-x86_64.dmg",
        f"kstudio-{NEW}-windows-x64-setup.exe",
        f"kstudio-{NEW}-windows-arm64-setup.exe",
        f"kstudio-{NEW}-linux-x86_64.tar.gz",
        f"kstudio-{NEW}-linux-aarch64.tar.gz",
        f"kstudio-{NEW}-linux-x86_64.deb",
        f"kstudio-{NEW}-linux-aarch64.deb",
        f"kstudio-{NEW}-linux-x86_64.rpm",
        f"kstudio-{NEW}-linux-x86_64.AppImage",
        f"kstudio-{NEW}-linux-x86_64.pkg.tar.zst",
    ]


def mixed_releases() -> list:
    """The main repo mixes products; the newest kstudio *stable* release wins."""
    return [
        release("kbox-v9.9.9", ["kbox-9.9.9-linux-amd64.tar.gz"]),
        release(f"kstudio-v{NEW}", all_assets()),
        release(f"kstudio-v{CUR}"),
        release("kstudio-v9.9.9", draft=True),
        release("kstudio-v8.8.8-rc.1", prerelease=True),
    ]


def expected_asset() -> str | None:
    system, machine = platform.system(), platform.machine().lower()
    arm = machine in ("arm64", "aarch64")
    if system == "Darwin":
        return f"kstudio-{NEW}-macos-{'arm64' if arm else 'x86_64'}.dmg"
    if system == "Windows":
        return f"kstudio-{NEW}-windows-{'arm64' if arm else 'x64'}-setup.exe"
    # A bare binary in target/debug is Installed::App on Linux: no direct
    # download link, only the release page (package installs differ).
    return None


class Mock:
    """One GitHub releases endpoint with switchable responses and recorded calls."""

    def __init__(self, releases: list):
        self.state = {"mode": "200", "etag": ETAG, "body": json.dumps(releases).encode()}
        self.requests: list[dict] = []
        self.server = None
        self.thread = None
        self.url = ""
        self.port = 0

    def start(self):
        outer = self

        class Handler(BaseHTTPRequestHandler):
            def do_GET(self):
                outer.requests.append({
                    "path": self.path,
                    "headers": {k.lower(): v for k, v in self.headers.items()},
                })
                mode = outer.state["mode"]
                if mode == "304":
                    self.send_response(304)
                    self.send_header("ETag", outer.state["etag"])
                    self.send_header("Content-Length", "0")
                    self.end_headers()
                    return
                if mode == "503":
                    self.send_response(503)
                    self.send_header("Content-Length", "0")
                    self.end_headers()
                    return
                body = outer.state["body"]
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("ETag", outer.state["etag"])
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)

            def log_message(self, *args):
                pass

        self.server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        self.port = self.server.server_address[1]
        self.url = f"http://127.0.0.1:{self.port}/repos/kense-labs/kense/releases?per_page=100"
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()

    def stop(self):
        if self.server is None:
            return
        self.server.shutdown()
        self.server.server_close()
        self.thread.join(timeout=5)
        self.server = None

    def set(self, mode=None, releases=None):
        if mode:
            self.state["mode"] = mode
        if releases is not None:
            self.state["body"] = json.dumps(releases).encode()


def cli(binary: Path, url: str | None, cache: Path, as_json=True, timeout=45):
    env = os.environ.copy()
    if cache:
        env["KSTUDIO_HOME"] = str(cache.parent / "profile")
    env.pop("KSTUDIO_UPDATE_URL", None)
    env.pop("KSTUDIO_UPDATE_CACHE", None)
    if url:
        env["KSTUDIO_UPDATE_URL"] = url
        # The mock is on loopback. A system proxy would otherwise forward the
        # request (and can answer 502 when the target port is closed).
        for key in ("HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY",
                    "http_proxy", "https_proxy", "all_proxy"):
            env.pop(key, None)
        env["NO_PROXY"] = "127.0.0.1,localhost"
    if cache:
        env["KSTUDIO_UPDATE_CACHE"] = str(cache)
    cmd = [str(binary), "updates"] + (["--json"] if as_json else [])
    return subprocess.run(cmd, env=env, capture_output=True, text=True, timeout=timeout)


def ok_json(proc) -> dict:
    assert proc.returncode == 0, f"exit={proc.returncode}, stderr={proc.stderr.strip()}"
    return json.loads(proc.stdout)


def age_cache(cache: Path, seconds: int):
    data = json.loads(cache.read_text())
    data["fetched_at"] = int(time.time()) - seconds
    cache.write_text(json.dumps(data))


def assert_download(update: dict):
    want = expected_asset()
    got = update.get("download")
    if want is None:
        # Linux bare binary: either the release page only, or a Linux asset when
        # the binary happens to live in a package/tarball install path.
        assert got is None or "linux-" in got, f"unexpected download: {got}"
    else:
        assert got is not None and got.endswith(want), f"expected {want}, got {got}"


RESULTS: list[str] = []


class SkipCase(Exception):
    """An optional, external check cannot run (e.g. GitHub rate limit)."""


def case(name: str, fn):
    try:
        fn()
        print(f"PASS  {name}")
        RESULTS.append("pass")
    except SkipCase as exc:
        print(f"SKIP  {name}: {exc}")
        RESULTS.append("skip")
    except Exception as exc:
        print(f"FAIL  {name}: {exc}")
        RESULTS.append("fail")


def lifecycle(binary: Path):
    """One cache file from the first look through every fallback branch."""
    with tempfile.TemporaryDirectory(prefix="kstudio-update-e2e-") as tmp:
        cache = Path(tmp) / "update.json"
        empty_cache = Path(tmp) / "no-cache" / "update.json"
        mock = Mock(mixed_releases())
        mock.start()
        try:
            def first_look():
                proc = cli(binary, mock.url, cache)
                data = ok_json(proc)
                assert data["current"] == CUR, data
                update = data["update"]
                assert isinstance(update, dict), f"no update offered: {data}"
                assert update["version"] == NEW, update
                assert update["page"] == (
                    f"https://github.com/kense-labs/kense/releases/tag/kstudio-v{NEW}"
                ), update["page"]
                assert_download(update)
                assert len(mock.requests) == 1, f"calls: {len(mock.requests)}"
                headers = mock.requests[0]["headers"]
                assert headers.get("accept") == "application/vnd.github+json", headers
                assert headers.get("x-github-api-version") == "2022-11-28", headers
                assert headers.get("user-agent", "").startswith("kstudio/"), headers
                assert "authorization" not in headers and "cookie" not in headers, headers
                assert "if-none-match" not in headers, headers
                saved = json.loads(cache.read_text())
                assert saved["etag"] == ETAG, saved
                assert saved["release"]["tag_name"] == f"kstudio-v{NEW}", saved

            case("200: mixed products -> newest kstudio stable, headers, cache", first_look)

            def within_ttl():
                before = len(mock.requests)
                data = ok_json(cli(binary, mock.url, cache))
                assert data["update"]["version"] == NEW, data
                assert len(mock.requests) == before, "TTL must not issue a request"

            case("TTL: a fresh cache sends zero requests", within_ttl)

            def not_modified():
                age_cache(cache, TTL + 60)
                mock.set(mode="304")
                before = len(mock.requests)
                data = ok_json(cli(binary, mock.url, cache))
                assert data["update"]["version"] == NEW, data
                assert len(mock.requests) == before + 1
                headers = mock.requests[-1]["headers"]
                assert headers.get("if-none-match") == ETAG, headers
                saved = json.loads(cache.read_text())
                assert saved["fetched_at"] >= int(time.time()) - 5, "304 must refresh the cache"

            case("304: If-None-Match reuses the release and refreshes the cache", not_modified)

            def http_error():
                age_cache(cache, TTL + 60)
                mock.set(mode="503")
                proc = cli(binary, mock.url, cache)
                assert proc.returncode == 1, proc.stdout
                data = json.loads(proc.stdout)
                assert data["stale"] and data["verdict"] == "unconfirmed" and data["source"] == "fallback", data
                assert data["update"]["version"] == NEW, data

            case("503 + stale cache: falls back to the old result", http_error)

            def offline():
                age_cache(cache, TTL + 60)
                calls = len(mock.requests)
                mock.stop()
                proc = cli(binary, mock.url, cache)
                assert proc.returncode == 1, proc.stdout
                data = json.loads(proc.stdout)
                assert data["stale"] and data["verdict"] == "unconfirmed", data
                assert data["update"]["version"] == NEW, data
                assert len(mock.requests) == calls, "server was stopped"
                age_cache(cache, TTL + 60)
                text = cli(binary, mock.url, cache, as_json=False)
                assert text.returncode == 1, text.stderr
                assert "尚无法核实" in text.stdout and "最新版本" not in text.stdout, text.stdout
                assert "更新内容：" in text.stdout, text.stdout

            case("offline + stale cache: falls back, text output still shows the update", offline)

            def offline_without_cache():
                proc = cli(binary, mock.url, empty_cache)
                assert proc.returncode == 1, f"exit={proc.returncode}, stdout={proc.stdout}"
                data = json.loads(proc.stdout)
                assert "error" in data, data
                assert "无法连接 GitHub" in data["error"]["message"], data

            case("offline without a cache: reports the error and exits 1", offline_without_cache)
        finally:
            mock.stop()


def no_update(binary: Path):
    with tempfile.TemporaryDirectory(prefix="kstudio-update-e2e-") as tmp:
        cache = Path(tmp) / "update.json"
        mock = Mock([release(f"kstudio-v{CUR}"), release("kbox-v9.9.9")])
        mock.start()
        try:
            data = ok_json(cli(binary, mock.url, cache))
            assert data["update"] is None, data
            text = cli(binary, mock.url, cache, as_json=False)
            assert text.returncode == 0, text.stderr
            assert f"已核实当前版本 {CUR} 无更新" in text.stdout, text.stdout
        finally:
            mock.stop()


def only_other_products(binary: Path):
    with tempfile.TemporaryDirectory(prefix="kstudio-update-e2e-") as tmp:
        cache = Path(tmp) / "update.json"
        mock = Mock([release("kbox-v9.9.9"), release("kbox-v3.4.3")])
        mock.start()
        try:
            data = ok_json(cli(binary, mock.url, cache))
            assert data["update"] is None, data
        finally:
            mock.stop()


def http_error_without_cache(binary: Path):
    with tempfile.TemporaryDirectory(prefix="kstudio-update-e2e-") as tmp:
        cache = Path(tmp) / "update.json"
        mock = Mock(mixed_releases())
        mock.set(mode="503")
        mock.start()
        try:
            proc = cli(binary, mock.url, cache)
            assert proc.returncode == 1, f"exit={proc.returncode}, stdout={proc.stdout}"
            data = json.loads(proc.stdout)
            assert "GitHub 返回了 503" in data["error"]["message"], data
        finally:
            mock.stop()


def negative_metadata(binary: Path):
    with tempfile.TemporaryDirectory(prefix="kstudio-update-negative-") as tmp:
        mock = Mock([])
        mock.start()
        try:
            scenarios = [
                ("legacy tag", [release(f"v{NEW}")], "no_release"),
                ("invalid semver", [release("kstudio-v01.9.9")], "no_release"),
                ("missing arch", [release(f"kstudio-v{NEW}", ["other-architecture.dmg"])], "missing_asset"),
                ("missing checksum", [release(f"kstudio-v{NEW}", all_assets()[1:])], "missing_checksum"),
                ("same version offline", [release(f"kstudio-v{CUR}")], "current"),
            ]
            for index, (name, releases, verdict) in enumerate(scenarios):
                mock.set(mode="200", releases=releases)
                cache = Path(tmp) / str(index) / "update.json"
                data = ok_json(cli(binary, mock.url, cache))
                if expected_asset() is not None or verdict not in ("missing_asset", "missing_checksum"):
                    assert data["verdict"] == verdict, (name, data)
                if verdict == "current":
                    age_cache(cache, TTL + 10)
                    mock.set(mode="503")
                    proc = cli(binary, mock.url, cache)
                    data = json.loads(proc.stdout)
                    assert proc.returncode == 1 and data["stale"] and data["verdict"] == "unconfirmed", data
                    text = cli(binary, mock.url, cache, as_json=False)
                    assert "已核实" not in text.stdout and "已是最新" not in text.stdout, text.stdout
        finally:
            mock.stop()


def live(binary: Path):
    """Optional: one real request to kense-labs/kense, with a private cache."""
    with tempfile.TemporaryDirectory(prefix="kstudio-update-live-") as tmp:
        cache = Path(tmp) / "update.json"
        proc = cli(binary, None, cache, timeout=60)
        if proc.returncode != 0:
            message = ""
            try:
                message = json.loads(proc.stdout).get("error", {}).get("message", "")
            except (ValueError, AttributeError):
                message = proc.stderr.strip()
            # The unauthenticated API allows 60 requests/hour per IP. A shared
            # egress address can be exhausted by other traffic; that is not a
            # product failure, so report SKIP instead of a red result.
            if "403" in message or "429" in message or "rate limit" in message.lower():
                raise SkipCase(f"GitHub 未认证 API 限额已用完：{message}")
        data = ok_json(proc)
        assert data["current"] == CUR, data
        update = data["update"]
        if update is not None:
            assert "kense-labs/kense" in update["page"], update
            assert re.match(r"^\d+\.\d+", update["version"]), update
        saved = json.loads(cache.read_text())
        tag = (saved.get("release") or {}).get("tag_name", "")
        assert not tag or tag.startswith("kstudio-v"), tag
        assert saved["etag"], "GitHub must send an ETag"
        print(f"      live release = {tag or '<none>'}")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--bin", help="path to a debug kstudio binary (default: target/debug/kstudio)")
    parser.add_argument("--live", action="store_true", help="also check the real kense-labs/kense API")
    args = parser.parse_args()

    if args.bin:
        binary = Path(args.bin)
    else:
        name = "kstudio.exe" if os.name == "nt" else "kstudio"
        binary = ROOT / "target" / "debug" / name
    if not binary.is_file():
        print(f"missing binary: {binary}\nBuild it with: cargo build --locked -p kstudio --bin kstudio")
        return 2
    print(f"binary: {binary}")
    print(f"version: {CUR}, expected download: {expected_asset() or 'release page only (Linux)'}")

    lifecycle(binary)
    case("same version: no update, CLI says up to date", lambda: no_update(binary))
    case("only kbox releases: never offers a wrong update", lambda: only_other_products(binary))
    case("503 without a cache: reports the error and exits 1", lambda: http_error_without_cache(binary))
    case("invalid versions, missing metadata and stale same-version never report latest", lambda: negative_metadata(binary))
    if args.live:
        case("live: real kense-labs/kense API", lambda: live(binary))

    failed, skipped = RESULTS.count("fail"), RESULTS.count("skip")
    passed = RESULTS.count("pass")
    print(f"\n{passed}/{len(RESULTS)} cases passed" + (f", {skipped} skipped" if skipped else ""))
    return 1 if failed or not RESULTS else 0


if __name__ == "__main__":
    sys.exit(main())
