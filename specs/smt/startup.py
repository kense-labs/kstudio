"""Startup decisions before opening the first window, for every valid setting.

Model the fallback reads in main.rs and shell_env.rs against the defaults
and ranges shipped by the registry. Window eligibility is before path
sanitization and deduplication. The Rust differential test covers JSONC.
"""
import json
from pathlib import Path

from z3 import And, Bools, If, Not, Or, Real, Solver, String, sat, unsat

config = Path(__file__).resolve().parents[2] / "native/crates/config"
core = json.loads((config / "core-settings.json").read_text())
stable = json.loads((config / "core-settings-stable.json").read_text())
extra = json.loads((config / "port-settings.json").read_text())
mode, seconds = String("mode"), Real("seconds")
explicit_mode, explicit_time, explicit_full, fullscreen = Bools("user_mode user_time user_full fullscreen")
cli, finder, last, folder, backup = Bools("cli finder last folder backup")


def clamp(value, minimum, maximum):
    return If(value < minimum, minimum, If(value > maximum, maximum, value))


for quality, schema in [("dev", {**core, **extra}), ("stable", {**core, **stable, **extra})]:
    restore = schema["window.restoreWindows"]
    full = schema["window.restoreFullscreen"]
    timeout = schema["application.shellEnvironmentResolutionTimeout"]
    solver = Solver()
    solver.add(Or(*(mode == val for val in restore["enum"])))
    registered = If(explicit_mode, mode, restore["default"])
    # A launch with paths can restore only in preserve mode. Without paths
    # the single-window and folder-only policies further restrict candidates.
    eligible = Or(And(registered == "preserve", Or(folder, backup)),
                  And(Not(cli), Not(finder), Or(
                      And(registered == "all", Or(folder, backup)),
                      And(registered == "one", last, Or(folder, backup)),
                      And(registered == "folders", folder))))
    early = If(explicit_mode, mode, "all")
    candidate = And(Not(And(Or(cli, finder), early != "preserve")),
                    early != "none", Or(early != "one", last),
                    Or(folder, And(backup, early != "folders")))
    full_value = If(explicit_full, fullscreen, full["default"])
    expected_time = clamp(If(explicit_time, seconds, timeout["default"]), timeout["minimum"], timeout["maximum"])
    early_time = If(explicit_time, clamp(seconds, 1, 120), 10)
    if solver.check(Or(candidate != eligible, full_value != And(explicit_full, fullscreen),
                       expected_time != early_time)) != unsat:
        raise AssertionError((quality, solver.model()))
    if solver.check(And(cli, eligible, Not(And(candidate, Not(cli))))) != sat:
        raise AssertionError("Missing preserve-mode counterexample to unconditional CLI suppression")
    print(quality, "startup restore eligibility, fullscreen default and timeout bounds verified")
