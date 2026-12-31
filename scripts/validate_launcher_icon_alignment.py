"""Check the KStudio macOS application and status icons against KWork."""
from __future__ import annotations

import argparse
import hashlib
import json
import plistlib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def digest(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--reference", type=Path, default=ROOT.parent / "kwork/resources/build/icon.icns")
    parser.add_argument("--candidate", type=Path, default=ROOT / "build/KStudio.app/Contents/Resources/KStudio.icns")
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    target = args.candidate.parent
    sources = {
        args.candidate.name: args.reference,
        "Assets.car": args.reference.with_name("Assets.car"),
        "KStudioTemplate.png": args.reference.parents[1] / "tray/orca-menu-barTemplate.png",
        "KStudioTemplate@2x.png": args.reference.parents[1] / "tray/orca-menu-barTemplate@2x.png",
    }
    icon_project = args.reference.parents[1] / "icon-source/icon.icon"
    artwork = {
        "icon-1024.png": args.reference.with_suffix(".png"),
        "kstudio.png": args.reference.with_suffix(".png"),
        "kstudio.ico": args.reference.with_suffix(".ico"),
        "KStudio.icon/icon.json": icon_project / "icon.json",
        "KStudio.icon/Assets/logo.svg": icon_project / "Assets/logo.svg",
    }

    def compare(folder, references):
        files = {}
        for name, source in references.items():
            ref = digest(source)
            actual = digest(folder / name)
            files[name] = dict(source=str(source), reference_sha256=ref, candidate_sha256=actual, equal=ref == actual)
        return files

    files = compare(target, sources)
    assets = compare(ROOT / "assets", artwork)
    info = plistlib.loads((target.parent / "Info.plist").read_bytes())
    expected = dict(CFBundleIconName="KCode", CFBundleIconFile=args.candidate.name,
                    CFBundleIdentifier="com.kense.kstudio", CFBundleName="KStudio")
    valid = all(info.get(k) == v for k, v in expected.items()) and all(item["equal"] for group in (files, assets) for item in group.values())
    result = dict(status="pass" if valid else "fail", files=files, artwork=assets,
                  bundle={k: info.get(k) for k in expected})
    encoded = json.dumps(result, ensure_ascii=False, indent=2) + "\n"
    if args.output:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(encoded)
    print(encoded, end="")
    return 0 if valid else 1


if __name__ == "__main__":
    raise SystemExit(main())
