"""Static language and file icon extensions for --icon-gallery --associations."""
from __future__ import annotations

from io import BytesIO
import json
from pathlib import Path


# One color per selection source. Even the two rejected extensions have
# recognizable markers so a stale or incorrectly enabled rule cannot pass.
COLORS = {
    "plain": "80858b", "suffix": "0097da", "compound": "33ba67",
    "pattern": "a04adb", "name": "ec8937", "user": "d83295",
    "project": "198577", "path": "f1c740", "path_light": "3055be",
    "fixed": "90b637", "pinned": "885638", "disabled": "e32433",
    "restricted": "51164c",
}

# The Explorer sorts the single .kstudio directory before these root files.
EXPECTED = {
    "basic.LUM": "suffix",
    "basic.spec.lum": "compound",
    "disabled.offline": "plain",
    "fallback.unknown": "plain",
    "fixed.brand": "fixed",
    "main.k": "path",
    "named.api.lum": "name",
    "personal.desk": "user",
    "pinned.brand": "pinned",
    "project.shared": "project",
    "restricted.local": "plain",
    "service.api.lum": "pattern",
}


def expected(trusted: bool) -> dict[str, str]:
    if trusted:
        return {**EXPECTED, "restricted.local": "restricted"}
    return EXPECTED


def stage(home: Path, profile: Path, trusted: bool) -> Path:
    """Create a project and inert extensions inside a fresh test home."""
    if profile.resolve() != home.resolve() / "kstudio":
        raise ValueError("Expected a disposable kstudio profile in the test home")
    project = home / "studio-demo"
    project.mkdir()
    settings = project / ".kstudio"
    settings.mkdir()
    extensions = profile / "extensions"
    extensions.mkdir()

    def write(path: Path, data: dict) -> None:
        with path.open("x", encoding="utf-8") as target:
            json.dump(data, target)

    def extension(root: Path, name: str, contributions: dict) -> Path:
        folder = root / f"sample.{name}"
        folder.mkdir(parents=True)
        write(folder / "package.json", {"publisher": "sample", "name": name,
              "version": "1.0.0", "engines": {"vscode": "*"}, "contributes": contributions})
        return folder

    extension(extensions, "languages", {"languages": [
        {"id": "compound", "extensions": [".spec.lum"]},
        {"id": "name", "filenames": ["named.api.lum"]},
        {"id": "pattern", "filenamePatterns": ["*.api.lum"]},
        {"id": "suffix", "extensions": [".lum", ".desk", ".shared", ".brand"]},
        {"id": "user"}, {"id": "project"}, {"id": "path"},
    ]})
    extension(extensions, "disabled", {"languages": [{"id": "disabled", "extensions": [".offline"]}]})
    write(profile / "extensions_state.json", {"disabled": ["sample.disabled"]})
    extension(settings / "extensions", "restricted",
              {"languages": [{"id": "restricted", "extensions": [".local"]}]})
    icons = extension(extensions, "icons", {"iconThemes": [
        {"id": "associations", "label": "Language sample", "path": "./theme.json"}]})
    write(icons / "theme.json", {
        "iconDefinitions": {key: {"iconPath": f"./{key}.svg"} for key in COLORS},
        "file": "plain",
        "fileExtensions": {"brand": "fixed"},
        "fileNames": {"pinned.brand": "pinned"},
        "languageIds": {key: key for key in COLORS if key not in ("plain", "fixed", "pinned", "path_light")},
        "light": {"languageIds": {"path": "path_light"}},
    })
    for key, color in COLORS.items():
        (icons / f"{key}.svg").write_text(
            f'<svg viewBox="0 0 16 16"><path fill="#{color}" d="M2 1H9L14 6V15H2Z"/>'
            '<path fill="#fff" opacity=".65" d="M9 1L14 6H9Z"/></svg>', encoding="ascii")
    write(profile / "desktop.json", {"version": 1, "workbench.iconTheme": "associations",
          "files.associations": {"*.desk": "user", "*.shared": "user", "*.k": "user", "*.brand": "user"}})
    (settings / "settings.json").write_text(
        '{\n  // Project overrides and a path-specific selector\n  "files.associations": {'
        '"*.shared": "project", "**/studio-demo/main.k": "path", "**/other/*.desk": "project"}\n}\n',
        encoding="utf-8")
    for name in EXPECTED:
        (project / name).write_text("fn main() {}\n" if name == "main.k" else "", encoding="utf-8")
    if trusted:
        # Reproduce storage.k's saved preference only for this newly created,
        # data-only fixture. Never apply this to a supplied workspace or VSIX.
        folder = bytes(project.resolve())
        key = 14695981039346656037
        for byte in folder:
            key = ((key ^ byte) * 1099511628211) % 2**64
        grants = profile / "workspace_trust"
        grants.mkdir()
        (grants / f"{key:016x}").write_bytes(folder)
    return project


def verify(shot: Path, dark: bool, trusted: bool) -> None:
    """Check each sampled marker in the native window, allowing display profile conversion."""
    try:
        from PIL import Image, ImageCms
    except ImportError as exc:
        raise RuntimeError("--associations needs Pillow for screenshot verification") from exc
    with Image.open(shot) as image:
        pixels = image.convert("RGB")
        if image.info.get("icc_profile"):
            profile = ImageCms.ImageCmsProfile(BytesIO(image.info["icc_profile"]))
            pixels = ImageCms.profileToProfile(pixels, profile, ImageCms.createProfile("sRGB"))
    scale = pixels.width // 1280
    if scale not in (1, 2) or pixels.height != 820 * scale or pixels.width != 1280 * scale:
        raise RuntimeError(f"Expected a 1280 × 820 window at 1x or 2x, got {pixels.size}")

    def check(label: str, key: str, x: float, y: float) -> None:
        if key == "path" and not dark:
            key = "path_light"
        cx, cy = int(x * scale), int(y * scale)
        radius = 2 * scale
        center = pixels.crop((cx - radius, cy - radius, cx + radius, cy + radius))
        count, actual = max(center.getcolors())
        expected = bytes.fromhex(COLORS[key])
        if count < 0.9 * center.width * center.height or max(abs(a - b) for a, b in zip(actual, expected)) > 12:
            raise RuntimeError(f"{shot.name} {label} expected {key} #{COLORS[key]}, got {actual} ({count} pixels)")
        print(f"PASS {shot.name} {label} {key} {actual}")

    markers = expected(trusted)
    for index, name in enumerate(sorted(markers, key=str.lower)):
        check(name, markers[name], 84.5, 140 + index * 23)
    check("main.k tab", "path", 337, 60.5)
    check("main.k breadcrumb", "path", 335, 88.5)

    badge = pixels.crop(tuple(v * scale for v in (12, 798, 71, 814)))
    count, color = max(badge.getcolors(badge.width * badge.height))
    reference = bytes.fromhex("16784B" if trusted else "4D60FD")
    if count < badge.width * badge.height // 2 or max(abs(a - b) for a, b in zip(color, reference)) > 12:
        raise RuntimeError(f"{shot.name} badge expected #{reference.hex()}, got {color} ({count} pixels)")
    print(f"PASS {shot.name} badge {color}")
