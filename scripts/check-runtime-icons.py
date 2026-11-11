#!/usr/bin/env python3
"""Static guard for runtime UI icon names (stdlib only).

`src/ui/kit.rs::icon` resolves a name through `Assets::load`; a name that is
not registered in the `icons!(...)` macro in `src/ui/assets.rs` silently
renders as an empty SVG. The compiler, the unit tests and the runtime-parity
contract all stay green -- the app just shows a blank square. This script
parses that whitelist and scans the six files that build the runtime UI, then
asserts every icon-name literal is registered.

    python3 scripts/check-runtime-icons.py

Modeled on scripts/check-runtime-parity.py: no third-party dependency, a clear
PASS/FAIL line, exit status 0 on success and 1 on drift.

Covered literal forms (see extract_call_sites / extract_body_literals):
  * icon("name", ...) and .icon("name")       -- first argument
  * icon_only("id", "name")                   -- second argument
  * empty_state(theme, "name", ...)           -- second argument
  * color_icon(theme, "name", ...)            -- second argument
  * section_title_with_icon(..., "name")      -- fourth argument
  * frame_with_icon(..., "name")              -- fourth argument
  * label_with_icon(theme, "name", ...)       -- second argument
  * group_label(theme, "title", "name")       -- third argument
  * act("label", "name", ...)                 -- second argument (menu items)
  * Glyph::Icon("name")                       -- first argument
  * static return literals inside the small icon-mapping function bodies
    (RuntimePage::icon, action_icon, metric_icon, command_group_icon,
     notice_icon, dialog_icon, event_kind_icon, image_detail_tab_icon,
     table_icon)
Bare `Some("...")` elsewhere (Chinese labels, ids, ...) is deliberately not
scanned, and Chinese `label.contains("...")` / match-arm keys are filtered, so
ordinary Chinese strings are never mistaken for icon names. Arguments are
read positionally (by balanced-paren parsing), so multiline calls, trailing
commas and conditional icon expressions are handled and no surrounding
text/label string is ever picked up.
"""
from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

WHITELIST_FILE = "src/ui/assets.rs"
# Every page, not just the runtime container: an icon name that is unregistered
# anywhere in the UI is equally invisible to the user. CALL_SITES that name a
# specific file stay scoped to that file; the generic icon()/.icon() rules now
# cover all of src/ui/*.rs.
SCAN_FILES = tuple(
    str(path.relative_to(ROOT))
    for path in sorted((ROOT / "src" / "ui").glob("*.rs"))
)
# (label, call-site regex, 0-based index of the argument carrying the icon name).
# The trailing `\(` and the negative lookbehind keep color_icon/action_icon/
# icon_only/section_title_with_icon from being matched as the plain `icon`
# function. `act` is the menu-item closure in menu.rs; its second argument is
# the glyph (previously an unregistered name slipped through here).
CALL_SITES = (
    ("icon() / .icon()", r"(?<![A-Za-z0-9_])icon\(", 0),
    ("icon_only()", r"(?<![A-Za-z0-9_])icon_only\(", 1),
    ("empty_state()", r"(?<![A-Za-z0-9_])empty_state\(", 1),
    ("color_icon()", r"(?<![A-Za-z0-9_])color_icon\(", 1),
    ("section_title_with_icon()", r"(?<![A-Za-z0-9_])section_title_with_icon\(", 3),
    ("frame_with_icon()", r"(?<![A-Za-z0-9_])frame_with_icon\(", 3),
    ("label_with_icon()", r"(?<![A-Za-z0-9_])label_with_icon\(", 1),
    ("group_label()", r"(?<![A-Za-z0-9_])group_label\(", 2),
    ("Glyph::Icon()", r"(?<![A-Za-z0-9_])Glyph::Icon\(", 0),
)

# `act(label, glyph, ..)` is a menu-item helper in menu.rs, but ServicesView
# also has a method called `act(service, ACTION, ..)` whose second argument is
# a verb, not an icon. Scope that rule to the file where it means "glyph".
CALL_SITES_BY_FILE = (
    ("act() [menu]", "src/ui/menu.rs", r"(?<![A-Za-z0-9_])act\(", 1),
)

# (label, file, function-signature regex). These functions are small lookup
# tables whose only ASCII literals are icon names; Chinese match/contains keys
# are filtered out by is_icon_name().
BODY_FUNCS = (
    ("RuntimePage::icon()", "src/ui/runtime.rs", r"fn\s+icon\s*\(self\)"),
    ("action_icon()", "src/ui/runtime.rs", r"fn\s+action_icon\s*\("),
    ("metric_icon()", "src/ui/runtime.rs", r"fn\s+metric_icon\s*\("),
    ("command_group_icon()", "src/ui/runtime.rs", r"fn\s+command_group_icon\s*\("),
    ("notice_icon()", "src/ui/runtime.rs", r"fn\s+notice_icon\s*\("),
    ("dialog_icon()", "src/ui/runtime.rs", r"fn\s+dialog_icon\s*\("),
    ("event_kind_icon()", "src/ui/runtime.rs", r"fn\s+event_kind_icon\s*\("),
    ("image_detail_tab_icon()", "src/ui/runtime.rs", r"fn\s+image_detail_tab_icon\s*\("),
    ("table_icon()", "src/ui/table.rs", r"fn\s+table_icon\s*\("),
)

CALL_SITE_RES = [(label, re.compile(pat), idx) for label, pat, idx in CALL_SITES]
BODY_FUNC_RES = [(label, rel, re.compile(pat)) for label, rel, pat in BODY_FUNCS]
STRING_RE = re.compile(r'"([^"]+)"')
CONTAINS_RE = re.compile(r'contains\s*\(\s*"([^"]+)"')
# A match-arm pattern such as "CPU" => or "网络" | "卷" => is a lookup key,
# not an icon name. Some keys (CPU, Compose) are ASCII and icon-shaped, so
# they must be excluded before validating the arm's return value.
MATCH_KEY_RE = re.compile(r'"[^"\n]+"(?:\s*\|\s*"[^"\n]+")*\s*=>')
RAW_STRING_START = re.compile(r'(?:br|cr|r)(#*)"')

# Icon names are kebab-case ASCII tokens ("trash-2", "fl-activity", ...).
# Requiring that shape keeps ordinary strings (Chinese text, ids with spaces,
# paths, ...) from ever being reported as unknown icons. Uppercase is allowed
# so a case typo is still checked against the whitelist.
ICON_SHAPE = re.compile(r"[A-Za-z0-9][A-Za-z0-9-]*")


def is_icon_name(token: str) -> bool:
    return ICON_SHAPE.fullmatch(token) is not None


def line_of(text: str, pos: int) -> int:
    return text.count("\n", 0, pos) + 1


def build_mask(text: str) -> str:
    """Same-length copy of `text` with comments and literal contents blanked.

    Blanking (not deleting) keeps absolute indices and newlines aligned with
    the original, so delimiter counting and call-site search can transparently
    ignore anything that lives inside a string, char literal or comment.
    """
    n = len(text)
    out = list(text)

    def blank(a: int, b: int) -> None:
        for k in range(a, min(b, n)):
            if out[k] != "\n":
                out[k] = " "

    i = 0
    while i < n:
        c = text[i]
        prev = text[i - 1] if i else " "
        # Raw string r"..." / r#"..."# (also br#/cr#), only at a token start.
        if c in "rbc" and not (prev.isalnum() or prev == "_"):
            rs = RAW_STRING_START.match(text, i)
            if rs:
                terminator = '"' + "#" * len(rs.group(1))
                end = text.find(terminator, i + rs.end())
                end = n if end < 0 else end + len(terminator)
                blank(i, end)
                i = end
                continue
        # Line comment (also covers /// doc comments).
        if c == "/" and i + 1 < n and text[i + 1] == "/":
            j = text.find("\n", i + 2)
            j = n if j < 0 else j
            blank(i, j)
            i = j
            continue
        # Block comment.
        if c == "/" and i + 1 < n and text[i + 1] == "*":
            j = text.find("*/", i + 2)
            j = n if j < 0 else j + 2
            blank(i, j)
            i = j
            continue
        # String literal, honoring backslash escapes.
        if c == '"':
            j = i + 1
            while j < n:
                if text[j] == "\\":
                    j += 2
                    continue
                if text[j] == '"':
                    j += 1
                    break
                j += 1
            blank(i, j)
            i = j
            continue
        # Char literal 'X' / '\X' (as opposed to a lifetime 'a / 'static).
        if c == "'":
            if i + 1 < n and text[i + 1] == "\\":
                j = i + 2
                while j < n:
                    if text[j] == "\\":
                        j += 2
                        continue
                    if text[j] == "'":
                        j += 1
                        break
                    j += 1
                blank(i, j)
                i = j
                continue
            if i + 2 < n and text[i + 2] == "'":
                blank(i, i + 3)
                i += 3
                continue
            # A lifetime: leave it as-is.
        i += 1
    return "".join(out)


def parse_whitelist(text: str) -> set[str]:
    """Collect the names registered by the `icons!(...)` invocation."""
    m = re.search(r"icons!\s*\(", text)
    if not m:
        return set()
    open_paren = m.end() - 1
    # The invocation body is a flat list of string literals, commas, newlines,
    # trailing commas and // comments (whose parens are balanced). Strip the
    # line comments, then walk parens to find the invocation's closing ')'.
    region = re.sub(r"//[^\n]*", "", text[open_paren:])
    depth = 0
    for idx, ch in enumerate(region):
        if ch == "(":
            depth += 1
        elif ch == ")":
            depth -= 1
            if depth == 0:
                return set(STRING_RE.findall(region[1:idx]))
    return set()


def parse_call(mask: str, open_paren: int) -> tuple[int, list[tuple[int, int]]]:
    """Return (closing-paren index, argument index ranges) for a call."""
    depth = 1
    args: list[tuple[int, int]] = []
    start = open_paren + 1
    n = len(mask)
    i = start
    while i < n:
        c = mask[i]
        if c in "([{":
            depth += 1
        elif c in ")]}":
            depth -= 1
            if depth == 0:
                args.append((start, i))
                return i, args
        elif c == "," and depth == 1:
            args.append((start, i))
            start = i + 1
        i += 1
    return -1, args


def extract_call_sites(rel: str, text: str, mask: str) -> list[tuple[str, int, str, str]]:
    """Extract icon names from the documented call forms, by argument position."""
    refs: list[tuple[str, int, str, str]] = []
    rules = list(CALL_SITE_RES)
    rules += [
        (label, re.compile(pat), idx)
        for label, only_file, pat, idx in CALL_SITES_BY_FILE
        if only_file == rel
    ]
    for label, pattern, arg_index in rules:
        for m in pattern.finditer(mask):
            open_paren = m.end() - 1
            if mask[open_paren] != "(":
                continue
            close, args = parse_call(mask, open_paren)
            if close < 0 or arg_index >= len(args):
                continue
            s, e = args[arg_index]
            arg_text = text[s:e]
            for sm in STRING_RE.finditer(arg_text):
                name = sm.group(1)
                if not is_icon_name(name):
                    continue
                pos = s + sm.start()
                refs.append((rel, line_of(text, pos), name, label))
    return refs


def find_fn_body(mask: str, pattern: re.Pattern) -> tuple[int, int] | None:
    """Return the (open-brace, close-brace) range of a function body."""
    m = pattern.search(mask)
    if not m:
        return None
    brace = mask.find("{", m.end())
    if brace < 0:
        return None
    depth = 0
    for i in range(brace, len(mask)):
        if mask[i] == "{":
            depth += 1
        elif mask[i] == "}":
            depth -= 1
            if depth == 0:
                return brace, i
    return None


def extract_body_literals(
    files: dict[str, tuple[str, str]], errors: list[str]
) -> list[tuple[str, int, str, str]]:
    """Validate static return values of the small icon-mapping functions.

    Those bodies contain only icon-name literals plus Chinese match/contains
    keys. Every remaining ASCII icon-shaped literal is an icon reference;
    limiting the scan to these bodies keeps ordinary Chinese strings and
    `Some("...")` elsewhere from being misread as icon names.
    """
    refs: list[tuple[str, int, str, str]] = []
    for label, rel, pattern in BODY_FUNC_RES:
        entry = files.get(rel)
        if entry is None:
            errors.append(f"{rel}: {label} file not scanned")
            continue
        text, mask = entry
        located = find_fn_body(mask, pattern)
        if located is None:
            errors.append(f"{rel}: {label} body not found")
            continue
        b, c = located
        body = text[b + 1 : c]
        excluded = {cm.start(1) for cm in CONTAINS_RE.finditer(body)}
        for km in MATCH_KEY_RE.finditer(body):
            for sm in STRING_RE.finditer(km.group(0)):
                excluded.add(km.start() + sm.start(1))
        found = 0
        for sm in STRING_RE.finditer(body):
            if sm.start(1) in excluded:
                continue
            name = sm.group(1)
            if not is_icon_name(name):
                continue
            pos = b + 1 + sm.start()
            refs.append((rel, line_of(text, pos), name, label))
            found += 1
        if found == 0:
            errors.append(f"{rel}: {label} yielded no icon names (did it change?)")
    return refs


def main() -> int:
    errors: list[str] = []

    wl_path = ROOT / WHITELIST_FILE
    if not wl_path.is_file():
        print(f"runtime icons: FAILED ({WHITELIST_FILE} missing)")
        return 1
    whitelist = parse_whitelist(wl_path.read_text(encoding="utf-8"))
    if not whitelist:
        print(f"runtime icons: FAILED (no icon names parsed from {WHITELIST_FILE})")
        return 1

    refs: list[tuple[str, int, str, str]] = []
    files: dict[str, tuple[str, str]] = {}
    for rel in SCAN_FILES:
        path = ROOT / rel
        if not path.is_file():
            errors.append(f"{rel}: missing file")
            continue
        text = path.read_text(encoding="utf-8")
        mask = build_mask(text)
        files[rel] = (text, mask)
        refs.extend(extract_call_sites(rel, text, mask))

    refs.extend(extract_body_literals(files, errors))

    illegal = [r for r in refs if r[2] not in whitelist]
    legal = len(refs) - len(illegal)

    by_kind: dict[str, int] = {}
    for r in refs:
        by_kind[r[3]] = by_kind.get(r[3], 0) + 1

    if errors or illegal:
        print("runtime icons: FAILED")
        for e in errors:
            print(f"  {e}")
        for f, line, name, _kind in illegal:
            print(f"  {f}:{line} {name}")
        print(
            f"  references={len(refs)} legal={legal} "
            f"illegal={len(illegal)} whitelist={len(whitelist)}"
        )
        return 1

    print(f"runtime icons: OK ({len(whitelist)} registered icon names)")
    print(f"  references={len(refs)} legal={legal} illegal={len(illegal)}")
    for label, _pattern, _idx in CALL_SITES:
        print(f"    {label}: {by_kind.get(label, 0)}")
    for label, _rel, _pattern in BODY_FUNCS:
        print(f"    {label}: {by_kind.get(label, 0)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
