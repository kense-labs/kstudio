"""Check that settings stay discoverable, resettable and documented."""
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[1]


def read(path: str) -> str:
    return (ROOT / path).read_text(encoding="utf-8")


def check() -> None:
    view = read("src/interfaces/settings_view.k")
    rows = re.findall(r'setting_(?:row_shell|toggle_row)\(\s*ui, st, p, [^,]+, "([\w.]+)"', view)
    docs = read("docs/preferences.md")
    registry = read("src/domain/preferences.k")
    switches = re.findall(r'if id == (\w+) \{ return "([\w.]+)"; \}', registry)
    controller = read("src/application/app_controller.k")
    menu = read("src/interfaces/context_menu.k")
    storage = read("src/infrastructure/storage.k")
    schema_text = read("src/domain/json_schema.k")
    if not switches or f"const COUNT: i64 = {len(switches)};" not in registry:
        raise SystemExit("Incomplete switch registry")
    for src, hook in ((view, "ci_match(key, q)"), (view, "app_controller::change_preference(st, id"),
                      (menu, "preferences::lookup(sk)"), (menu, "preferences::default_on(id)"),
                      (schema_text, "preferences::lookup(key)"),
                      (storage, "json_codec::j_bool(root, preferences::key(id)"),
                      (storage, "json_codec::jb_bool(buf, preferences::key(id)"),
                      (controller, "p.switches[id] = preference(st, id)"),
                      (controller, "update_switch(st, id, prefs.switches[id]")):
        if hook not in src:
            raise SystemExit(f"Missing profile switch integration {hook}")
    defaults = re.search(r"switches: bool\[(\d+)\] = \[(.*?)\]", storage)
    if not defaults or int(defaults[1]) != len(switches) or len(defaults[2].split(", ")) != len(switches):
        raise SystemExit("Profile storage size mismatch")
    # A preference that only round-trips through its getter and setter cannot
    # change editor behavior. Require a read outside the mapping and toolbar.
    runtime = "\n".join([controller, *(read(f"src/interfaces/{panel}.k")
                         for panel in ("ide_editor", "ide_sidebar", "ide_panel", "ide_view"))])
    fields = set(re.findall(r"\bst\.(\w+)", "\n".join(
        line for line in runtime.splitlines() if "preferences::" not in line and not line.lstrip().startswith("//")
    )))
    for index, (symbol, key) in enumerate(switches):
        field = symbol.lower()
        if field not in fields:
            raise SystemExit(f"No runtime use for {key}")
        if (registry.count(f"if id == {symbol} {{ return if zh") != 2 or
                not re.search(rf"if id == {symbol} \{{ return [1235];", registry)):
            raise SystemExit(f"Missing section or translation for {key}")
        default = "true" if f"if id == {symbol} {{ return true;" in registry else "false"
        if (f"const {symbol}: i64 = {index};" not in registry or
                f"preferences::{symbol} {{ return st.{field};" not in controller or
                f"preferences::{symbol} {{ st.{field} = enabled;" not in controller or
                not re.search(rf"^\s+{field}:\s*bool\s*=\s*{default},", controller, re.M) or
                defaults[2].split(", ")[index] != default or
                f"| `{key}` | {default} |" not in docs):
            raise SystemExit(f"Missing mapping or inconsistent default for {key}")
    dynamic = {key for _, key in switches}
    rows.extend(key for _, key in switches)
    if not rows or len(rows) != len(set(rows)):
        raise SystemExit("Missing or duplicate settings rows")
    reset = set(re.findall(r'sk == "([\w.]+)"', menu))
    searchable = set(re.findall(r'ci_match\("([\w.]+) ', view))
    reference = set(re.findall(r'^\| `([\w.]+)` \|', docs, re.M))
    schema = set(re.findall(r'key == "([\w.]+)"', schema_text))
    searchable.update(dynamic)
    reset.update(dynamic)
    schema.update(dynamic)
    mapped = {"workbench.panel.alignment": "panel_align", "application.language": "displayLocale", "workbench.sideBar.location": "sidebar_on_right",
              "workbench.statusBar.visible": "status_bar_visible"}
    for name, ids in (("reset", reset), ("reference", reference)):
        mismatch = set(rows) ^ ids
        if mismatch:
            raise SystemExit(f"{name} mismatch {sorted(mismatch)}")
    for key in rows:
        if key not in searchable or (key not in mapped and key not in schema):
            raise SystemExit(f"Missing search or schema entry for {key}")
        if key not in dynamic and f'"{mapped.get(key, key)}"' not in storage:
            raise SystemExit(f"Missing storage mapping for {key}")
    print(f"PASS {len(rows)} settings, search IDs, reset handlers, storage keys and documentation")


if __name__ == "__main__":
    check()
