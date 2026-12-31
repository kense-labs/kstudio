"""Run the installed font icon tests against a pinned Seti VSIX from Open VSX."""
from __future__ import annotations

import argparse
import hashlib
import io
import json
from pathlib import Path
import stat
import subprocess
import tempfile
from typing import NamedTuple
import zipfile

from run_isolated import ROOT, isolated_env


class SetiTheme(NamedTuple):
    extension: str
    theme_id: str
    glyph_count: int
    folders: tuple[str, ...] = ()


PACKAGES = {
    "faa94ed78cc227bb84aca0f2924a1aff6f3b59b9fb45ef509884459afab452eb": SetiTheme(
        "l-igh-t.vscode-theme-seti-folder-1.3.0", "vs-seti-folder", 383,
        ("icons/folder_dark.svg", "icons/folder_light.svg", "icons/folder_opened.svg")),
    "42aa976b88c2876848c949b2710bf239f334033bbc5e72944ee6ecf68d420399": SetiTheme(
        "vscode.vscode-theme-seti-1.95.3", "vs-seti", 381),
}


def read_seti(vsix: Path) -> tuple[SetiTheme, bytes]:
    # Use the same byte snapshot for verification and consumption, even when
    # the caller points to a symlink or replaces the file during the test.
    path = vsix.resolve(strict=True)
    if not path.is_file():
        raise ValueError(f"Expected a regular VSIX file at {path}")
    with path.open("rb") as stream:
        data = stream.read(256 * 1024)
    theme = PACKAGES.get(hashlib.sha256(data).hexdigest())
    if theme is None:
        raise ValueError("Expected Open VSX Seti 1.95.3 or Seti folder 1.3.0")
    return theme, data


def stage_seti(vsix: Path, home: Path) -> str:
    """Create a fresh static extension in a disposable KStudio profile."""
    theme, data = read_seti(vsix)
    if home.is_symlink():
        raise ValueError("Expected an isolated profile directory")
    extensions = home / "extensions"
    extensions.mkdir()
    ext = extensions / theme.extension
    ext.mkdir()
    (ext / "icons").mkdir()
    # Destination paths come only from this allowlist. Do not extract the
    # archive, follow links or load the extension's preview HTML or scripts.
    with zipfile.ZipFile(io.BytesIO(data)) as archive:
        labels = ("package.nls.json",) if theme.theme_id == "vs-seti" else ()
        for name in ("package.json", *labels, "icons/vs-seti-icon-theme.json", "icons/seti.woff", *theme.folders):
            member = archive.getinfo(f"extension/{name}")
            if member.is_dir() or stat.S_ISLNK(member.external_attr >> 16):
                raise ValueError(f"Expected a static file for {name}")
            with (ext / name).open("xb") as target:
                target.write(archive.read(member))
    with (home / "desktop.json").open("x", encoding="utf-8") as settings:
        json.dump({"version": 1, "workbench.iconTheme": theme.theme_id}, settings)
    return theme.theme_id


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("vsix", type=Path)
    args = parser.parse_args()
    try:
        theme, data = read_seti(args.vsix)
    except (OSError, RuntimeError, ValueError) as error:
        parser.error(str(error))
    with tempfile.TemporaryDirectory(prefix="kstudio-font-") as tmp:
        home = Path(tmp)
        vsix = home / f"{theme.extension}.vsix"
        vsix.write_bytes(data)
        subprocess.run([ROOT / "build/icon_font_test", vsix, theme.theme_id, str(theme.glyph_count)],
                       cwd=ROOT, env=isolated_env(home), check=True)


if __name__ == "__main__":
    main()
