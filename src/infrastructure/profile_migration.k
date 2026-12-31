// One-way Rust profile configuration import.
// Workspace and extension state intentionally remain owned by KStudio.
namespace profile_migration;

import std;
import os;
import json;

const MAX_CONFIG_BYTES: i64 = 65536;
const MAX_REPORT_BYTES: i64 = 16384;

struct MigrationReport {
    ok:              bool       = false,
    source_profile:  u8[..512]  = "",
    target_profile:  u8[..512]  = "",
    copied:          i64        = 0,
    skipped:         i64        = 0,
    rejected:        i64        = 0,
    missing:         i64        = 0,
    message:         u8[..256]  = "",
}

fn path_fits(path: const u8[:]) -> bool
    ensures path_limit: result == (path.len > 0 && path.len <= 512)
{
    return path.len > 0 && path.len <= 512;
}

fn config_fits(size: i64) -> bool
    ensures config_limit: result == (size >= 2 && size <= MAX_CONFIG_BYTES)
{
    return size >= 2 && size <= MAX_CONFIG_BYTES;
}

fn canonical_dir(input: const u8[:], out: u8[..512]&) -> bool {
    out.clear();
    var resolved: u8[>..] = [];
    if !path_fits(input) || !os::is_dir(input) || !realpath(input, resolved) { return false; }
    if !path_fits(resolved[..]) { return false; }
    out.append(resolved[..]);
    return true;
}

fn valid_json(raw: const u8[:]) -> bool {
    if !config_fits(raw.len) { return false; }
    var nodes: json::Node[>..] = [];
    var decoded: u8[>..] = [];
    let root, err = json::parse(raw, nodes, decoded);
    return root && err.len == 0;
}

fn append_report(report: MigrationReport&, msg: const u8[:]) {
    report.message.clear();
    let n = if msg.len > 256 { 256 } else { msg.len };
    if n > 0 { report.message.append(msg[0..n]); }
}

fn copy_config(source: const u8[:], target: const u8[:], name: const u8[:], report: MigrationReport&) -> bool {
    let src = str(source, "/", name);
    let dst = str(target, "/", name);
    let src_kind = stat_kind(src, false);
    if src_kind == 0 { report.missing += 1; return true; }
    if src_kind != 1 || stat_size(src, false) > MAX_CONFIG_BYTES { report.rejected += 1; return false; }
    var raw: u8[>..] = [];
    if !os::read_file(src, raw) || !valid_json(raw[..]) { report.rejected += 1; return false; }
    if stat_kind(dst, false) != 0 { report.skipped += 1; return true; }
    if !os::write_file_atomic(dst, raw[..]) { report.rejected += 1; return false; }
    report.copied += 1;
    return true;
}

fn write_report(target: const u8[:], report: const MigrationReport&) -> bool {
    var out: u8[>..] = [];
    out.append("{\"version\":1,\"ok\":");
    json::format_bool(out, report.ok);
    out.append(",\"sourceProfile\":"); json::format_string(out, report.source_profile[..]);
    out.append(",\"targetProfile\":"); json::format_string(out, report.target_profile[..]);
    out.append(",\"copied\":"); format(out, report.copied);
    out.append(",\"skipped\":"); format(out, report.skipped);
    out.append(",\"rejected\":"); format(out, report.rejected);
    out.append(",\"missing\":"); format(out, report.missing);
    out.append(",\"message\":"); json::format_string(out, report.message[..]);
    out.append("}\n");
    if out.len > MAX_REPORT_BYTES { return false; }
    return os::write_file_atomic(str(target, "/migration-report.json"), out[..]);
}

fn migrate_profile(source: const u8[:], target: const u8[:], report: MigrationReport&) -> bool {
    report = MigrationReport { .. };
    if !canonical_dir(source, report.source_profile) { append_report(report, "source profile is not a real directory"); return false; }
    if !os::make_dir_all(target) || !canonical_dir(target, report.target_profile) {
        append_report(report, "target profile is not writable");
        return false;
    }
    if report.source_profile[..] == report.target_profile[..] {
        append_report(report, "source and target profiles are identical");
        let _ = write_report(target, report);
        return false;
    }
    let a = copy_config(report.source_profile[..], report.target_profile[..], "desktop.json", report);
    let b = copy_config(report.source_profile[..], report.target_profile[..], "keybindings.json", report);
    report.ok = a && b && report.rejected == 0;
    if report.ok { append_report(report, "configuration import completed"); }
    else if report.message.len == 0 { append_report(report, "configuration import rejected"); }
    let wrote = write_report(report.target_profile[..], report);
    return report.ok && wrote;
}
