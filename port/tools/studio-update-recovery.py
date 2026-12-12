"""Run the macOS update helper on disposable bundles with no GUI or signing account."""
from pathlib import Path
import os
import plistlib
import shutil
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[2]
TARGET = ROOT / "native/target"
APP = TARGET / "release/KStudio.app/Contents/MacOS/KStudio"


def fixture(parent, version):
    app = parent / "KStudio.app"
    contents = app / "Contents"
    (contents / "MacOS").mkdir(parents=True)
    # Even the relaunch fixture only runs true.
    executable = contents / "MacOS/KStudio"
    shutil.copyfile("/usr/bin/true", executable)
    executable.chmod(0o755)
    (contents / "Info.plist").write_bytes(plistlib.dumps({
        "CFBundleExecutable": "KStudio",
        "CFBundleIdentifier": "com.kense.kstudio",
        "CFBundleShortVersionString": version,
    }))
    subprocess.run(["/usr/bin/codesign", "--force", "--sign", "-", app], check=True)
    return app


def main():
    with tempfile.TemporaryDirectory(prefix="kstudio-ship-") as home, \
            tempfile.TemporaryDirectory(dir=TARGET, prefix="update-test-") as second:
        env = os.environ.copy()
        if os.stat(home).st_dev != os.stat(second).st_dev:
            env["KSTUDIO_TEST_SECOND_VOLUME"] = second
            print("Cross-volume copy check enabled", flush=True)
        else:
            env.pop("KSTUDIO_TEST_SECOND_VOLUME", None)
            print("One volume available, exercising the copy path directly", flush=True)
        tests = [ROOT / "port/tools/cargo-test"]
        subprocess.run([*tests, "update::"], cwd=ROOT, check=True, env=env)
        if os.environ.get("UPDATE_CHECK_PACKAGES"):
            subprocess.run([*tests, "--ignored", "the_packaged_builds_verify_as_the_update_check_expects"],
                           cwd=ROOT, check=True)
        else:
            print("Signed release fixtures unavailable, skipping signed package installation", flush=True)

        env.update(HOME=home, KSTUDIO_BACKGROUND_DESKTOP_CHECK="1")
        installed = fixture(Path(home) / "installed", "1.0")
        staged = fixture(Path(second) / "candidate", "2.0")
        backup = installed.with_name(".KStudio.app.old")
        backup.mkdir()
        (backup / "marker").write_bytes(b"previous")
        original = [(path, path.read_bytes()) for root in (installed, staged, backup)
                    for path in root.rglob("*") if path.is_file()]
        for restart in (False, True):
            previous = subprocess.Popen(["/usr/bin/true"])
            previous.wait(timeout=5)
            args = [APP, "--apply-update", str(previous.pid), staged, installed]
            if restart:
                args.append("--relaunch")
            run = subprocess.run(args, env=env, capture_output=True, text=True, timeout=30)
            if run.returncode != 1 or "not signed with a Developer ID" not in run.stderr:
                raise AssertionError(run.stderr)
            launched = [line.split("relaunched ", 1)[1] for line in run.stderr.splitlines() if "relaunched " in line]
            if launched != ([str(installed / "Contents/MacOS/KStudio")] if restart else []):
                raise AssertionError(run.stderr)
            if any(path.read_bytes() != data for path, data in original):
                raise AssertionError("Rejected update modified a bundle or recovery copy")
        print("Release helper refused both ad-hoc updates and honored the restart choice")


if __name__ == "__main__":
    main()
