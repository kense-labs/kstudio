"""Exercise rejection using the actual native proof report from this build."""
from pathlib import Path
import re
import sys

from check_proofs import check


def main() -> None:
    report = Path(sys.argv[1]).read_text(encoding="utf-8")
    check(report)
    invalid = {
        "missing compiler": report.partition("\n")[2],
        "missing run": report[:report.rindex("\n", 0, report.rindex(" verify "))],
        "empty run": re.sub(r"obligations=\d+", "obligations=0", report, count=1),
        "missing summary": report[:report.rindex("summary:")],
        # Mutate the uncached production application run specifically. The
        # report also contains cached module/test summaries, so replacing the
        # first global occurrence does not exercise the production guard.
        "cached application run": re.sub(
            r"(k verify main\.k --no-cache --solver builtin --stats.*?summary:.*?\bcached=)0",
            r"\g<1>1",
            report,
            count=1,
            flags=re.S,
        ),
        "contract present only in module reports": report.replace("ensures no_prefix:", "ensures removed:", 1),
        "missing production run boundary": re.sub(r"^stats:.*\nsummary:.*\n", "", report, count=1, flags=re.M),
    }
    for label in ("literal_tab", "quote_policy", "valid_delay", "valid_size", "exact_delay", "follow_system", "scale_bounds", "bounded_step", "match_taps", "automatic", "no_clobber", "accepts_empty", "no_prefix", "complete_command", "invalidate", "current_only", "reject_preview",
                  "retain_edits", "clamp_tail", "accept_current", "available", "rights", "file_required", "message", "budget", "lookahead", "restart", "owner",
                  "text_span", "reject_stale", "alias_bounds", "fresh_generation", "single_request", "relative_path",
                  "icon_row_bounds", "icon_preview_delay", "icons_inherit", "icons_disabled", "weaker", "qualified", "inside", "icons_no_truncation",
                  "icons_keep_override", "key_bounds", "has_file", "row_major", "within", "advance", "room", "whole_field",
                  "proportional", "acyclic", "accepted", "mask_capacity", "neutral_gray", "traversal", "clean_exit", "listing_budget", "simple_blur", "channels",
                  "label_bytes", "mask_span", "ascii_only", "short_label", "path_budget", "charge_exact", "mask_index",
                  "filter_budget", "alpha_bounds", "unsaturated", "color_range", "clipping_budget", "outline_limit",
                  "woff_count", "woff_bounds", "compressed_bound", "woff_aligned", "glyph_scalar", "glyph_table_end",
                  "glyph_points", "no_surrogate", "code_value", "explicit_size", "font_total", "font_span", "glyph_alpha",
                  "same_font_generation", "own_ordinal", "label_placeholder", "suffix_bounds",
                  "glob_accepts", "star_reachable", "dir_complete", "literal_offset", "association_admitted",
                  "association_tie", "rooted_accept", "cache_wrap", "association_span_ok", "association_ok",
                  "probe_capped", "probe_complete", "probe_wrap", "header_accept", "header_admit", "header_not_word",
                  "hint_accepts", "word_progress", "interpreter_bounds", "version_alphabet", "first_line_span", "auto_mode", "lsp_bound_reply",
                  "fresh_lexer", "transport_complete", "path_limit", "config_limit"):
        invalid[label] = report.replace(f"ensures {label}:", "ensures removed:")
    for issue in ("vacuous", "failed", "counterexamples", "unknown", "weak_spec"):
        invalid[issue] = report.replace(f"{issue}=0", f"{issue}=1", 1)
    for name, damaged in invalid.items():
        if damaged == report:
            raise SystemExit(f"Proof rejection test did not exercise {name}")
        try:
            check(damaged)
        except SystemExit:
            continue
        raise SystemExit(f"Invalid verification report accepted: {name}")
    print(f"PASS {len(invalid)} invalid verification reports rejected")


if __name__ == "__main__":
    main()
