"""Reject incomplete native verification, including a silent loss of proof scope."""
import re
import sys
from pathlib import Path

# Check semantic obligations independently of compiler bounds-check elimination.
REQUIRED = {
    "text_buffer::indent_width": "indent_bounds literal_tab configured_width fallback_width",
    "text_buffer::pair_enabled": "quote_policy bracket_policy",
    "preferences::hover_delay": "delay_bounds valid_delay default_delay",
    "preferences::terminal_size": "size_bounds valid_size default_size",
    "document_store::auto_save_deadline": "unscheduled not_early exact_delay saturated",
    "ide_state::resolve_dark": "follow_system fixed_light fixed_dark",
    "ide_state::clamp_ui_scale": "scale_bounds preserve_scale scale_floor scale_ceiling",
    "ide_state::scale_step": "bounded_step reset_scale increase decrease zoom_in zoom_out",
    "shortcut_match::double_shift": "valid_taps in_time match_taps",
    "app_controller::find_tab_target": "forward reverse unchanged",
    "walkthrough::contains": "setup basics valid",
    "walkthrough::total": "sizes invalid",
    "walkthrough::extra_index": "bounds legacy first last",
    "walkthrough::count": "bounded setup invalid",
    "kense_motion::caret_phase": "inactive visible hidden bounded",
    "kense_motion::reduce_frame_motion": "always delayed animated",
    "ide_state::clamp_quickpick_mode": "valid known invalid",
    "ide_state::can_name_document": "live same new_document accepted",
    "local_fs::accepts_workspace_selection": "fits new_only existing save file folder",
    "ide_state::testing_activity_visible": "reachable empty",
    "gpu_host::can_reuse_clear": "untouched background reuse",
    "kense_os_launch::settle_before_present": "input_only preserve settle",
    "async_worker::needs_consumer": "stopped external reuse first_request",
    "app_controller::appearance_pending": "idle unchanged wait_for_present",
    "kense_motion::should_fade_in": "first_draw unchanged immediate transition",
    "kense_motion::tooltip_dismissed": "click keep fresh",
    "kense_motion::theme_elapsed_ms": "duration invalid finished partial",
    "language_glob::fits": "glob_pattern glob_target glob_accepts",
    "language_glob::star": "star_empty star_separator star_step star_reachable",
    "language_glob::directory": "dir_empty dir_boundary dir_complete",
    "language_glob::literal_start": "literal_offset",
    "first_line::scan_limit": "probe_bounds probe_identity probe_capped probe_invalid",
    "first_line::rune_end": "probe_progress probe_width probe_complete",
    "first_line::next_slot": "probe_next probe_wrap probe_advance",
    "first_line_rules::can_register": "header_pattern header_id header_room header_accept",
    "first_line_rules::can_step": "header_index header_queue header_admit",
    "first_line_rules::boundary": "header_word header_not_word",
    "first_line_builtin::line_fits": "hint_bytes hint_accepts",
    "first_line_builtin::word_end": "word_progress",
    "first_line_builtin::basename_start": "interpreter_bounds empty_interpreter",
    "first_line_builtin::version_byte": "version_digits version_dot version_dash version_alphabet",
    "app_controller::snapshot_line_fits": "first_line_span first_line_available",
    "ide_state::accepts_language_mode": "auto_mode manual_mode",
    "app_controller::lsp_response_current": "lsp_bound_reply lsp_bound_diagnostics",
    "file_languages::rule_fits": "association_sizes association_room association_admitted",
    "file_languages::outranks": "association_priority reject_weaker_kind longer_association reject_shorter_key association_tie",
    "file_languages::rooted_fits": "rooted_length rooted_separator rooted_accept",
    "file_languages::advance_cache": "valid_cache_row cache_wrap cache_step",
    "kense_storage::association_span": "association_order association_bytes association_span_ok",
    "kense_storage::association_fits": "association_slot pattern_length language_length association_ok",
    "ext_declarative::next_lexer": "bounded_lexer fresh_lexer exhausted_lexer",
    "async_worker::language_fits": "transport_id transport_complete",
    "workspace_policy::resolve_file_icons": "icons_inherit icons_disabled icons_material",
    "app_controller::file_icon_choice_fits": "icons_allow_none icons_no_truncation icons_accept_id",
    "app_controller::apply_file_icon_choice": "icons_keep_override icons_apply_selection",
    "file_icons::valid_rule_lengths": "key_bounds id_bounds complete",
    "file_icons::suffix_start": "suffix_bounds empty_name",
    "file_icons::custom_capacity": "inside fits",
    "open_vsx::listing_fits": "valid_size listing_budget complete_listing",
    "stdio_proc::capture_result": "pending_child clean_exit reject_exit",
    "icon_assets::asset_fits": "bounded accept",
    "icon_assets::image_fits": "bounded accept",
    "icon_assets::allow_parent": "confined has_file accept",
    "icon_assets::pixel_offset": "inside row_major",
    "icon_svg::can_add": "room allowed",
    "icon_woff::header_fits": "woff_count woff_directory sfnt_directory woff_accepted",
    "icon_woff::span": "woff_bounds woff_span_ok",
    "icon_woff::stored_size": "compressed_bound compressed_ok",
    "icon_woff::align4": "woff_padding woff_aligned",
    "icon_glyph::request_fits": "font_length glyph_scalar glyph_percent glyph_request",
    "icon_glyph::table_fits": "glyph_table_start glyph_table_end glyph_table_accept",
    "icon_glyph::outline_fits": "glyph_points glyph_contours glyph_components glyph_outline_accept",
    "icon_font::scalar": "font_scalar no_surrogate scalar_allowed",
    "icon_font::hex_step": "code_range code_value valid_digit",
    "icon_font::size_or": "font_size explicit_size default_size",
    "icon_font::font_fits": "font_total font_file font_space",
    "icon_font::valid_span": "font_span font_bytes font_available",
    "icon_font::alpha": "glyph_alpha fully_opaque fully_clear",
    "icon_font::live_glyph": "same_font_generation glyph_ordinal glyph_current",
    "installed_icons::glyph_asset": "no_image_path own_ordinal glyph_asset_allowed",
    "installed_icons::label_token": "label_key label_delimiters label_placeholder",
    "icon_markup::label_fits": "label_count label_bytes label_allowed",
    "icon_markup::can_mask": "mask_span mask_allowed",
    "icon_labels::printable": "ascii_only printable_ascii",
    "icon_labels::valid_length": "short_label accept_length",
    "icon_labels::fits": "path_budget accept_command",
    "icon_stroke::charge": "stroke_budget charge_exact charge_accept",
    "icon_stroke::slot": "mask_index pixel_location",
    "icon_stroke::path_fits": "outline_limit outline_allowed",
    "icon_filters::pipeline_fits": "filter_budget pipeline_length supported",
    "icon_filters::sample_index": "exterior interior alpha_bounds",
    "icon_effects::dodge_denominator": "positive saturated unsaturated bounded",
    "icon_effects::color_luminosity": "color_range gray weights",
    "icon_refs::symbol_fits": "nonempty viewport_budget clipping_budget accepts",
    "icon_css::rule_fits": "capacity bounded accepted",
    "icon_css::expansion_fits": "bounded budget accepted",
    "icon_refs::output_limit": "bounded proportional",
    "icon_refs::fits": "bounded accept",
    "icon_refs::can_follow": "bounded acyclic accept",
    "icon_refs::lookup_result": "range found missing",
    "icon_effects::luminance_weight": "luma_range neutral_gray coefficients",
    "icon_effects::layers_fit": "layer_capacity mask_capacity sufficient",
    "icon_effects::can_visit": "nesting traversal permitted",
    "icon_effects::filter_fits": "filter_limit simple_blur supported",
    "icon_blur::kernel_fits": "bounds accept",
    "icon_blur::offset": "channels row_major",
    "installed_icons::valid_text": "bounded printable whole_field",
    "file_icons::valid_custom_entry": "text_span target_index valid_entry",
    "icon_worker::relative_fits": "directory asset within",
    "installed_icons::next_generation": "fresh_generation increment",
    "installed_icons::can_queue": "single_request queue_bound queue_ready",
    "installed_icons::accepts_reply": "reject_stale require_selection current_selection",
    "installed_icons::valid_asset": "valid_path alias_bounds accept_path",
    "icon_path::source": "full_path relative_path display_name",
    "app_controller::file_icon_step": "icon_row_bounds icon_down icon_up icon_wrap_last icon_wrap_first",
    "app_controller::icon_preview_due": "icon_preview_clock icon_preview_delay icon_preview_ready",
    "installed_icons::next_slot": "range wrap advance",
    "file_icons::prefer_rule": "missing weaker later",
    "file_icons::rule_score": "bounded base qualified both",
    "file_icons::count_dots": "bounded",
    "material_images::valid_region": "inside fits",
    "text_buffer::lex_target": "in_file small visible lookahead",
    "text_buffer::lex_start": "range owner restart extend",
    "text_buffer::clamp_col": "in_bounds preserve clamp_tail",
    "text_buffer::separator_for_edit": "history untouched inserted",
    "text_buffer::insertable_byte": "tab payload reject_control",
    "document_store::can_hide_pane": "retain_edits safe",
    "app_controller::matching_scope": "location expression accept_current",
    "app_controller::breakpoint_path_fits": "no_truncation complete",
    "local_fs::identity_matches": "available same unchanged accept",
    "local_fs::copied_mode_matches": "rights exact",
    "tasks_runner::task_selection_current": "identity unchanged exact",
    "tasks_runner::task_directory_allowed": "bounded contained eligible",
    "dap_client::launch_value_fits": "bounded file_required exact",
    "async_worker::git_request_fits": "path message complete",
    "k_tools::open_document_range": "inside budget exact",
    "k_tools::capture_range_valid": "inside accepts_empty exact",
    "async_worker::picker_can_continue": "bounded timeout exact",
    "exthost_bridge::configuration_event_lengths_fit": "exact",
    "app_controller::can_trash_entry": "same_target preserve_dirty matching_type eligible",
    "document_store::status_line": "reject_invalid bounded exact clamp_eof",
    "app_controller::next_term_match": "bounded wrap_first wrap_last",
    "terminal_pty::valid_find_span": "advances inside_line complete",
    "local_fs::relocated_path_fits": "source target complete",
    "local_fs::creation_path_fits": "nonempty bounded complete",
    "local_fs::prefetch_fits": "manual bounded exact",
    "app_controller::can_start_task": "active_workspace revoked complete_command accepted",
    "document_store::revision_after_read": "invalidate stable monotone",
    "document_store::include_merge_side": "current_only incoming_only both invalid",
    "text_buffer::eol_change_allowed": "reject_preview no_duplicate apply_change",
    "k_tools::search_record_fits": "bounded no_prefix exact",
    "k_tools::can_replace_search": "complete nonempty exact",
    "ide_sidebar::search_page_end": "bounded tail page",
    "local_fs::entry_path_fits": "exact reject_truncated",
    "local_fs::can_insert_children": "parent_exists room exact",
    "kense_workspace::explorer_scroll_start": "nonnegative short_list bounded last_page exact",
    "kense_workspace::explorer_window_end": "in_bounds entire_tail full_page",
    "kense_workspace::mode_accent_hex": "agents ide",
    "named_layouts::name_fits": "exact",
    "named_layouts::dimensions_valid": "primary secondary bottom",
    "platform_adapter::accessibility_state_for": "known none_unavailable ax_ready loaded_probed",
    "app_controller::save_to_workspace": "no_project automatic exact",
    "app_controller::can_start_service": "restricted trusted_allowed standalone",
    "workspace_policy::can_dispatch_worker": "stop_immediately deliver_active",
    "workspace_policy::allow_extension_code": "deny_untrusted deny_disabled exact",
    "workspace_policy::allow_workspace_shell": "restricted complete_command accept_valid",
    "workspace_policy::can_replace": "no_overlap inside_source complete",
    "document_store::next_identity": "positive unique",
    "document_store::focus_target": "first second bottom_left bottom_right reject_invalid",
    "document_store::response_current": "stale_rejected exact",
    "document_store::can_close": "retain_on_failure exact",
    "document_store::can_commit": "complete no_clobber exact",
    "document_store::can_write_destination": "new_path_absent writable_regular exact",
    "document_store::ordered_range": "no_overlap in_bounds exact",
    "document_store::after_close": "invalidate stable shift",
    "document_store::after_move": "moved preserved shifted_left shifted_right",
    "text_buffer::save_shape_valid": "complete_only",
    "text_buffer::span_fits": "iff_fits reject_oversize",
    "text_buffer::count_lines_capped": "bounded feasible",
    "text_buffer::bulk_slice_in_bounds": "exact",
    "ide_editor::visible_pane_rows": "valid_count fits tiny huge",
    "editor_grid::append_tab_position": "available full_rejected valid",
    "k_tools::valid_journal_span": "bounded accepts_empty exact",
    "k_tools::fits_stage": "exact",
    "k_tools::valid_match_span": "disjoint",
    "git_ops::single_file_change": "safe exists supported",
    "git_ops::hunk_action": "blocked stage_only unstage_only worktree_only",
    "git_ops::valid_hunk_span": "complete_header complete_hunk disjoint accepts_ordered",
    "profile_migration::path_fits": "path_limit",
    "profile_migration::config_fits": "config_limit",
}


def check(report: str) -> None:
    makefile = (Path(__file__).resolve().parents[1] / "Makefile").read_text(encoding="utf-8")
    required_runs = re.findall(r"^\t\$\(K\) verify (.*? --solver builtin --stats)$", makefile, re.M)
    actual_runs = re.findall(r"^\S+ verify (.*? --solver builtin --stats)$", report, re.M)
    if not re.match(r"^k v\d+\.\d+\.\d+\b", report) or not required_runs or actual_runs != required_runs:
        raise SystemExit("Missing compiler identity or unexpected verification scope")
    expected = {(fn, label) for fn, labels in REQUIRED.items() for label in labels.split()}
    # Tests may import production code even if it has been disconnected from
    # the actual IDE. Require every named property in the uncached app run.
    production = "main.k --no-cache --solver builtin --stats"
    if required_runs.count(production) != 1:
        raise SystemExit("Missing uncached main.k verification")
    seen = set()
    name = None
    pending = None
    current_run = None
    runs = 0
    for line in report.splitlines():
        command = re.fullmatch(r"\S+ verify (.*? --solver builtin --stats)", line)
        if command:
            if current_run is not None:
                raise SystemExit("Missing verification results before next run")
            current_run = command.group(1)
            name = None
        if line.startswith("fn "):
            name = line.split()[1]
        match = re.search(r"\[SMT-Verified \(builtin\)\] ensures (\w+):", line)
        if match and name and current_run == production and pending is None:
            seen.add((name, match.group(1)))
        if line.startswith("stats:"):
            if current_run is None or pending is not None:
                raise SystemExit("Missing verification summary")
            stats = dict(re.findall(r"(\w+)=(\w+)", line))
            pending = int(stats.get("obligations", 0))
            if pending <= 0 or stats.get("solver") != "builtin":
                raise SystemExit(f"Empty or unexpected proof run: {line}")
        if line.startswith("summary:"):
            counts = {k: int(v) for k, v in re.findall(r"(\w+)=(\d+)", line)}
            issues = ("counterexamples", "vacuous", "weak_spec", "unknown", "failed")
            if pending is None or any(counts.get(key) != 0 for key in issues):
                raise SystemExit(f"Unresolved verification: {line}")
            if counts.get("compiler_proved", -1) + counts.get("smt_verified", -1) != pending:
                raise SystemExit(f"Missing obligations: {line}")
            if current_run == production and counts.get("cached") != 0:
                raise SystemExit("Production verification must run without cached proofs")
            pending = None
            current_run = None
            runs += 1
    if runs != len(required_runs) or pending is not None:
        raise SystemExit("Incomplete proof log")
    if expected - seen:
        missing = ", ".join(f"{fn}.{label}" for fn, label in sorted(expected - seen))
        raise SystemExit(f"Missing builtin contract proofs: {missing}")
    print(f"PASS {runs} builtin runs, {len(expected)} required named postconditions")


if __name__ == "__main__":
    check(Path(sys.argv[1]).read_text(encoding="utf-8"))
