"""Diagnose startup with a disposable Kense OS supervisor and a real offline app.

This trace enables application stderr markers. It never writes acceptance receipts.
"""
from __future__ import annotations

import argparse
from dataclasses import replace
import hashlib
import json
import sys
import tempfile
import time
from pathlib import Path

from kense_os_frame import (BINARY, BUILD, MANIFEST, PROJECT, digest, primary_epoch, read_frame, source_digest,
                            workbench_features)

OS = PROJECT.parent / "kense/os"
sys.path.insert(0, str(OS / "src/infrastructure"))
import guest
import linux_platform
import wayland


def close_window(platform, instance, trace: dict, start: float, timeout: int) -> None:
    epoch = primary_epoch((instance.surface_dir / "windows").read_bytes())
    if not epoch or not instance.running:
        raise RuntimeError("no live primary window to close")
    event = {"request": "xdg_toplevel.close", "at_s": round(time.monotonic() - start, 3),
             "generation": instance.generation, "epoch": epoch}
    trace["events"].append(event)
    before = instance.read_output()
    if trace["options"].get("leave_before_close"):
        trace["events"].append({"request": "pointer_leave", "at_s": round(time.monotonic() - start, 3)})
        instance.send_wayland_event("15 0 0")
    instance.close_wayland_window(0, epoch)
    while instance.running and time.monotonic() - start < timeout:
        time.sleep(0.25)
    event.update(exit_code=instance.exit_code, closed_s=round(time.monotonic() - start, 3))
    output = instance.read_output()
    tail = output[len(before):] if output.startswith(before) else output
    if tail:
        event["close_output"] = tail[-4096:].decode("utf8", "replace")
        print("window close output", event["close_output"], flush=True)
    if instance.running or instance.exit_code != 0 or instance.error:
        raise RuntimeError(f"client failed to close cleanly at {event['closed_s']}s, {instance.error}")
    instance.thread.join(timeout=1)
    if (instance.slot, instance.generation, instance.manifest.id) not in platform.reap_exited():
        raise RuntimeError("closed client still owns the application slot")
    event["reaped"] = True
    print("PASS clean window close", event, flush=True)


def exercise_workbench(instance, workspace: Path, target: Path, trace: dict, start: float,
                       timeout: int, frame) -> None:
    def key(code: int) -> tuple[str, str]:
        return f"3 {code} 1", f"3 {code} 0"

    def control(code: int) -> tuple[str, ...]:
        return ("3 29 1", *key(code), "3 29 0")

    def take_pending_frame() -> bool:
        """Consume one published surface frame and advance the compositor image.

        The guest keeps one unpublished frame path as back pressure. Draining
        a frame left by the previous request before the next request makes the
        interaction trace deterministic. A new Wayland role also gets a new
        epoch, so the trace must accept both frame naming forms.
        """
        nonlocal frame
        if instance.surface_dir is None:
            return False
        paths = [instance.surface_dir / "frame"]
        paths.extend(sorted(instance.surface_dir.glob("frame-*-*")))
        for path in paths:
            if not path.is_file():
                continue
            payload = path.read_bytes()
            path.unlink()
            frame = read_frame(payload, frame)
            return True
        return False

    def dispatch(label: str, events: tuple[str, ...], expected: str) -> None:
        nonlocal frame
        event = {"request": label, "at_s": round(time.monotonic() - start, 3),
                 "payloads": events, "expected": expected}
        trace["events"].append(event)
        # A frame can be published just after the previous request was
        # accepted. Free the guest's one-frame publication slot first.
        take_pending_frame()
        previous = instance.read_output()
        print("start", label, event["at_s"], flush=True)
        for payload in events:
            instance.send_wayland_event(payload)
        # Do not attribute the previous presentation to a newly queued key.
        # Keep the action inside the trace-wide deadline. The former fixed
        # 80-second cap hid whether a slow software-Vulkan present would ever
        # complete after a document reopen.
        deadline = start + timeout
        received = False
        state_seen = False
        draw_recorded_at = None
        while time.monotonic() < deadline:
            time.sleep(0.25)
            if not instance.running:
                raise RuntimeError(f"exited during {label}: {instance.exit_code}, {instance.error}")
            output = instance.read_output()
            if not output.startswith(previous):
                raise RuntimeError("client diagnostics overflowed the output buffer")
            delta = output[len(previous):]
            if take_pending_frame():
                received = True
                features = workbench_features(frame)
                if frame.size != (1024, 768):
                    raise RuntimeError(f"unexpected frame size while exercising {label}")
                # A new file has only the line number and the insertion point.
                # Include its gutter when checking document content. The initial
                # welcome screen must already have passed workbench_features.
                if trace["options"]["exercise_documents"] or trace["options"]["exercise_editor"]:
                    lo, hi = frame.crop((52, 68, 1016, 736)).convert("L").getextrema()
                    features["document_contrast"] = hi - lo
                    drawn = hi - lo >= 32 and all(features["contrast"][region] >= 32
                                                   for region in ("toolbar", "rail", "status"))
                else:
                    drawn = features["drawn"]
                if not drawn:
                    frame.save(target / f"{label}-incomplete.png")
                    raise RuntimeError(f"incomplete workbench while exercising {label}")
            # A Kense OS surface can publish the frame file immediately after
            # the recorded draw, while the next gfx::frame marker is emitted
            # only when the following loop starts.  Requiring that later
            # marker loses a valid final interaction frame when the guest
            # remains in the present call.  The frame file is consumed above
            # and the output snapshot starts before this request, so require a
            # new draw record and the expected state after that record.  This
            # still rejects stale frames and stale diagnostics without making
            # the next-loop marker part of the interaction contract.
            draw_recorded = delta.rfind(b"KStudio workbench draw recorded frame=")
            if draw_recorded >= 0 and draw_recorded_at is None:
                draw_recorded_at = round(time.monotonic() - start, 3)
                # Preserve the first post-action draw diagnostics so a failed
                # state assertion can distinguish stale state from a present
                # stall. The normal failure tail contains only repeated frame
                # boundary markers after a long wait.
                event["draw_output"] = delta[draw_recorded:draw_recorded + 4096].decode("utf8", "replace")
                state_seen = expected.encode() in delta[draw_recorded:]
                event["draw_condition"] = {
                    "received": received,
                    "expected_in_delta": state_seen,
                    "draw_index": draw_recorded,
                }
            if draw_recorded >= 0 and expected.encode() in delta[draw_recorded:]:
                state_seen = True
            if received and state_seen:
                image = target / f"{label}.png"
                frame.save(image)
                event.update(observed_s=round(time.monotonic() - start, 3),
                             frame=image.name, png_sha256=digest(image), features=features,
                             output=delta.decode("utf8", "replace"))
                print("PASS", label, event["observed_s"], flush=True)
                return
        frame.save(target / f"{label}-last.png")
        event.update(draw_recorded=draw_recorded_at is not None,
                     draw_recorded_s=draw_recorded_at,
                     frame_published=received,
                     failure_kind=("draw_recorded_without_present" if draw_recorded_at is not None and not received
                                   else "no_draw_recorded" if draw_recorded_at is None
                                   else "frame_without_expected_state"))
        event["last_output"] = instance.read_output()[-2000:].decode("utf8", "replace")
        raise RuntimeError(f"no frame for {label}, wanted {expected}, got {instance.read_output()[-500:]!r}")

    if trace["options"]["exercise_layout"]:
        def click(x: int, y: int) -> tuple[str, ...]:
            return f"1 {x} {y}", "2 1 0", "2 0 0"

        dispatch("problems", click(36, 754), "sidebar=0 bottom=1 tab=0 picker=-1 right=0")
        dispatch("collapse", click(1001, 18), "sidebar=0 bottom=0 tab=0 picker=-1 right=0")
        dispatch("toggle", control(36), "sidebar=0 bottom=1 tab=0 picker=-1 right=0")
        dispatch("layout", click(975, 18), "sidebar=0 bottom=1 tab=0 picker=1 right=0")
        dispatch("primary", key(28), "sidebar=1 bottom=1 tab=0 picker=1 right=0")
        dispatch("escape", key(1), "sidebar=1 bottom=1 tab=0 picker=-1 right=0")
        return

    if trace["options"]["exercise_editor"]:
        def control_alt(code: int) -> tuple[str, ...]:
            return ("3 29 1", "3 56 1", *key(code), "3 56 0", "3 29 0")

        original = "读写 春天 春天\n".encode()
        first = workspace / "sample.txt"
        second = workspace / "separate.txt"
        with first.open("xb") as output:
            output.write(original)
        with second.open("xb") as output:
            output.write("第二页\n".encode())
        trace["original_sha256"] = digest(first)
        for index, source in enumerate((first, second)):
            dispatch(f"open-{index}", control(24), f"tabs={index} focus=3 picker=13")
            dispatch(f"type-{index}", (f"7 0 0\n{source.name}",), f"tabs={index} focus=3 picker=13")
            dispatch(f"read-{index}", key(28), f"tabs={index + 1} focus=4 picker=-1 dirty=0")
        dispatch("split", control(43), "panes=2 active=1")
        dispatch("join", control(43), "panes=1 active=1")
        dispatch("close-second", control(17), "tabs=1 focus=4 picker=-1 dirty=0")
        dispatch("find", control(33), "find=1 focus=9")
        dispatch("query", ("7 0 0\n春天",), "matches=2 replacement_bytes=0 find=1 focus=9")
        dispatch("replace", control_alt(33), "matches=2 replacement_bytes=0 find=1 focus=10")
        dispatch("replacement", ("7 0 0\n冬天",), "matches=2 replacement_bytes=6 find=1 focus=10")
        dispatch("previous-field", ("3 42 1", *key(15), "3 42 0"), "find=1 focus=9")
        dispatch("next-field", key(15), "find=1 focus=10")
        dispatch("one", key(28), "matches=1 replacement_bytes=6 find=1 focus=10")
        dispatch("all", control_alt(28), "matches=0 replacement_bytes=6 find=1 focus=10")
        dispatch("dismiss", key(1), "find=0 focus=4")
        if first.read_bytes() != original:
            raise RuntimeError("unsaved replacement unexpectedly changed the on-disk document")
        dispatch("save", control(31), "tabs=1 focus=4 picker=-1 dirty=0")
        if first.read_bytes() != "读写 冬天 冬天\n".encode() or second.read_bytes() != "第二页\n".encode():
            raise RuntimeError("edit went to the wrong document or did not preserve text and line endings")
        for source in (first, second):
            (target / source.name).write_bytes(source.read_bytes())
        trace["edited_sha256"] = digest(first)
        trace["unmodified_tab_sha256"] = digest(second)
        return

    destination = workspace / "notes.txt"
    if destination.exists():
        raise RuntimeError("document test requires an empty temporary workspace")
    dispatch("new", ("1 510 230", *control(49)), "tabs=1 focus=4 picker=-1 dirty=1")
    dispatch("preedit", ("8 0 6\n中文",), "tabs=1 focus=4 picker=-1 dirty=1 preedit_bytes=6")
    if destination.exists():
        raise RuntimeError("uncommitted preedit was saved")
    dispatch("commit", ("7 0 0\n中文编辑",), "tabs=1 focus=4 picker=-1 dirty=1 preedit_bytes=0")
    dispatch("save_as", control(31), "tabs=1 focus=3 picker=14 dirty=1")
    dispatch("name", ("7 0 0\nnotes.txt",), "tabs=1 focus=3 picker=14 dirty=1")
    dispatch("publish", key(28), "tabs=1 focus=4 picker=-1 dirty=0")
    first = destination.read_bytes()
    if first != "中文编辑".encode():
        raise RuntimeError(f"first save did not match the IME commit: {first!r}")
    trace["first_save_sha256"] = digest(destination)
    (target / "first-save.txt").write_bytes(first)
    dispatch("close_tab", control(17), "tabs=0 ")
    dispatch("open", control(24), "tabs=0 focus=3 picker=13")
    dispatch("path", ("7 0 0\nnotes.txt",), "tabs=0 focus=3 picker=13")
    dispatch("reopen", key(28), "tabs=1 focus=4 picker=-1 dirty=0")
    dispatch("edit", (*control(30), "7 0 0\nKStudio 编辑器"), "tabs=1 focus=4 picker=-1 dirty=1")
    dispatch("save", control(31), "tabs=1 focus=4 picker=-1 dirty=0")
    second = destination.read_bytes()
    if second != "KStudio 编辑器".encode():
        raise RuntimeError(f"second save did not match the edit: {second!r}")
    trace["second_save_sha256"] = digest(destination)
    (target / "second-save.txt").write_bytes(second)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--present-mode", choices=("fifo", "mailbox", "immediate"))
    parser.add_argument("--submit-thread", action="store_true",
                        help="enable Mesa Vulkan's asynchronous submit thread for diagnostics")
    parser.add_argument("--protocol", action="store_true")
    parser.add_argument("--gpu-fence", action="store_true", help="synchronize after rendering for timing only")
    parser.add_argument("--dark", action="store_true")
    parser.add_argument("--exercise-sidebar", action="store_true")
    actions = parser.add_mutually_exclusive_group()
    actions.add_argument("--exercise-documents", action="store_true")
    actions.add_argument("--exercise-editor", action="store_true")
    actions.add_argument("--exercise-layout", action="store_true")
    parser.add_argument("--leave-before-close", action="store_true",
                        help="diagnose teardown without pointer focus, separate from normal close")
    parser.add_argument("--exercise-relaunch", action="store_true",
                        help="close with the primary pane visible, relaunch and then collapse it")
    parser.add_argument("--resize-during-startup", action="store_true")
    parser.add_argument("--timeout", type=int, default=120)
    args = parser.parse_args()
    if args.exercise_relaunch:
        args.exercise_sidebar = True
    interacting = args.exercise_documents or args.exercise_layout or args.exercise_editor
    if interacting and (args.exercise_sidebar or args.protocol):
        parser.error("workbench exercises need independent runs without protocol logging")
    build = json.loads(BUILD.read_text())
    if build["binary_sha256"] != digest(BINARY) or build["source_sha256"] != source_digest():
        raise SystemExit("rebuild the current KStudio before tracing")
    root = OS / "build/wayland/root"
    manifest = linux_platform.load_manifest(MANIFEST.parent, "kstudio")
    manifest.env["KSTUDIO_TRACE_STARTUP"] = "1"
    if args.gpu_fence:
        manifest.env["KSTUDIO_TRACE_GPU_FENCE"] = "1"
    if args.dark:
        manifest = replace(manifest, args=("--zh", "--dark", "--ide"))
    target = PROJECT / "build/audit/shared-ide"
    target.mkdir(exist_ok=True, parents=True)
    prefix = "dark" if args.dark else "trace"
    if interacting:
        name = "editor" if args.exercise_editor else ("documents" if args.exercise_documents else "layout")
        target = Path(tempfile.mkdtemp(dir=target, prefix=f"{name}-{build['source_sha256'][:12]}-"))
        print("evidence", target.relative_to(PROJECT), flush=True)
    trace = {"scope": "diagnostic only, time since platform.launch returned",
             "binary_sha256": build["binary_sha256"], "source_sha256": build["source_sha256"],
             "manifest_sha256": digest(MANIFEST), "options": vars(args),
             "poll_interval_s": 0.25, "frames": [], "events": [], "status": "incomplete"}
    report = target / f"{prefix}-startup.json"
    report.write_text(json.dumps(trace, indent=2) + "\n")
    if args.present_mode:
        manifest.env["MESA_VK_WSI_PRESENT_MODE"] = args.present_mode
    if args.submit_thread:
        manifest.env["MESA_VK_ENABLE_SUBMIT_THREAD"] = "1"
    if args.protocol:
        manifest.env["WAYLAND_DEBUG"] = "client"
    with tempfile.TemporaryDirectory(prefix="kstudio-trace-") as workspace, guest.machine(**wayland.options(root)) as broker:
        platform = linux_platform.LinuxAppPlatform(broker, guest.knix, wayland_root=root)
        try:
            launch_start = time.monotonic()
            instance = platform.launch(manifest, BINARY, workspace_dir=Path(workspace))
            start = time.monotonic()
            trace["launch_s"] = round(start - launch_start, 3)
            previous = b""
            frame = None
            resized = False
            initial = None
            opened = False
            restored = False
            opened_pane = None
            first_generation = instance.generation
            while time.monotonic() - start < args.timeout:
                time.sleep(0.25)
                elapsed = round(time.monotonic() - start, 2)
                output = instance.read_output()
                if output != previous:
                    new = output[len(previous):] if output.startswith(previous) else output
                    print(elapsed, new.decode("utf8", "replace").strip(), flush=True)
                    previous = output
                if not instance.running:
                    trace["status"] = "early_exit"
                    trace["exit_code"] = instance.exit_code
                    print("exited", instance.exit_code, instance.error)
                    return 1
                if args.resize_during_startup and not resized and b"workbench draw recorded" in output:
                    trace["events"].append({"request": "resize", "at_s": round(time.monotonic() - start, 3)})
                    instance.resize_wayland(1024, 768)
                    print(elapsed, "requested resize during first presentation", flush=True)
                    resized = True
                path = instance.surface_dir / "frame"
                if path.is_file():
                    payload = path.read_bytes()
                    path.unlink()
                    received_s = round(time.monotonic() - start, 3)
                    frame = read_frame(payload, frame)
                    features = workbench_features(frame)
                    observation = {"received_s": received_s, "size": list(frame.size), "features": features,
                                   "rgba_sha256": hashlib.sha256(frame.tobytes()).hexdigest()}
                    trace["frames"].append(observation)
                    print(elapsed, frame.size, features, flush=True)
                    if not features["drawn"]:
                        continue
                    trace.setdefault("first_drawn_s", received_s)
                    if initial is None:
                        frame.save(target / f"{prefix}-{frame.width}x{frame.height}.png")
                    if not resized:
                        trace["events"].append({"request": "resize", "at_s": round(time.monotonic() - start, 3)})
                        instance.resize_wayland(1024, 768)
                        resized = True
                    elif frame.size == (1024, 768):
                        trace.setdefault("first_resized_s", received_s)
                        if interacting:
                            exercise_workbench(instance, Path(workspace), target, trace, start, args.timeout, frame)
                            close_window(platform, instance, trace, start, args.timeout)
                            snapshot = Path(workspace) / "kstudio/workspace_state.json"
                            (target / "workspace.json").write_bytes(snapshot.read_bytes())
                            trace["workspace_sha256"] = digest(snapshot)
                            persisted = json.loads(snapshot.read_bytes())
                            if persisted.get("ide_right_panel") is not False:
                                raise RuntimeError("removed panel enabled after interaction")
                            if args.exercise_layout:
                                if (persisted.get("ide_sidebar") is not True or
                                        persisted.get("ide_bottom_panel") is not True or
                                        persisted.get("ide_bottom_tab") != 0):
                                    raise RuntimeError("missing layout after close")
                                trace["status"] = "layout_saved"
                            elif args.exercise_editor:
                                trace["status"] = "multi_tab_split_find_replace_saved"
                            else:
                                trace["status"] = "documents_saved_and_reopened"
                            return 0
                        if not args.exercise_sidebar:
                            trace["status"] = "resize_observed"
                            return 0
                        # Compare the full interior of the primary pane, away
                        # from the pointer and the focus ring around the button.
                        pane = frame.crop((56, 70, 290, 690)).tobytes()
                        if initial is None:
                            initial = pane
                            print(elapsed, "opening primary sidebar", flush=True)
                        else:
                            changed = sum(initial[i:i+4] != pane[i:i+4] for i in range(0, len(pane), 4))
                            observation["pane_changed_pixels"] = changed
                            print(elapsed, "changed primary pane pixels", changed, flush=True)
                            if not opened and changed > 5000:
                                frame.save(target / f"{prefix}-opened.png")
                                trace["sidebar_opened_s"] = received_s
                                opened = True
                                if args.exercise_relaunch:
                                    opened_pane = pane
                                    close_window(platform, instance, trace, start, args.timeout)
                                    snapshot = Path(workspace) / "kstudio/workspace_state.json"
                                    persisted = json.loads(snapshot.read_bytes())
                                    if persisted.get("ide_sidebar") is not True or persisted.get("ide_right_panel") is not False:
                                        raise RuntimeError("incorrect panel state after window close")
                                    (target / f"{prefix}-workspace.json").write_bytes(snapshot.read_bytes())
                                    trace["workspace_sha256"] = digest(snapshot)
                                    instance = platform.launch(manifest, BINARY, workspace_dir=Path(workspace))
                                    if instance.generation == first_generation:
                                        raise RuntimeError("second launch did not create a new instance")
                                    trace["events"].append({"request": "relaunch", "generation": instance.generation,
                                                            "at_s": round(time.monotonic() - start, 3)})
                                    previous, frame, resized = b"", None, False
                                    continue
                                print(elapsed, "closing primary sidebar", flush=True)
                            elif opened and args.exercise_relaunch and not restored:
                                if pane != opened_pane:
                                    frame.save(target / f"{prefix}-unexpected-pane.png")
                                    trace["status"] = "restoration_mismatch"
                                    return 1
                                frame.save(target / f"{prefix}-relaunched.png")
                                restored = True
                                trace["sidebar_restored_after_restart_s"] = received_s
                                print(elapsed, "closing primary sidebar", flush=True)
                            elif opened and changed == 0:
                                frame.save(target / f"{prefix}-closed.png")
                                trace["sidebar_closed_s"] = received_s
                                if args.exercise_relaunch:
                                    close_window(platform, instance, trace, start, args.timeout)
                                    persisted = json.loads(snapshot.read_bytes())
                                    if persisted.get("ide_sidebar") is not False or persisted.get("ide_right_panel") is not False:
                                        raise RuntimeError("collapsed state missing after second close")
                                    (target / f"{prefix}-workspace-closed.json").write_bytes(snapshot.read_bytes())
                                    trace["workspace_closed_sha256"] = digest(snapshot)
                                trace["status"] = "sidebar_restored"
                                print("PASS primary sidebar opened and restored", flush=True)
                                return 0
                            else:
                                continue
                        trace["events"].append({"request": "close_sidebar" if opened else "open_sidebar",
                                                "at_s": round(time.monotonic() - start, 3)})
                        for event in ("1 94 18", "2 1 0", "2 0 0"):
                            instance.send_wayland_event(event)
            trace["status"] = "timeout"
            print("timed out after", trace["events"][-1] if trace["events"] else "launch", flush=True)
            return 2
        except Exception as exc:
            trace.update(status="error", error=str(exc))
            raise
        finally:
            platform.close()
            trace["platform_closed"] = True
            report.write_text(json.dumps(trace, indent=2) + "\n")


if __name__ == "__main__":
    raise SystemExit(main())
