// Decisions shared by workspace settings, backup recovery and extension workers.
// I/O and path canonicalization are kept in the infrastructure layer.
namespace workspace_policy;

import std;

const MAX_SETTINGS_BYTES: i64 = 1048576;
const MAX_DOCUMENT_KEY: i64 = 512;

// A missing layer inherits the previous one. Only JSON null hides icons,
// including when an unsupported ID overrides a disabled personal theme.
fn resolve_file_icons(inherited: bool, present: bool, is_null: bool) -> bool
    ensures icons_inherit: present || result == inherited
    ensures icons_disabled: !(present && is_null) || !result
    ensures icons_material: !(present && !is_null) || result
{
    return if present { !is_null } else { inherited };
}

fn allow_extension_code(trusted: bool, enabled: bool, requested: bool) -> bool
    ensures deny_untrusted: trusted || !result
    ensures deny_disabled: enabled || !result
    ensures exact: result == (trusted && enabled && requested)
{
    return trusted && enabled && requested;
}

fn allow_workspace_shell(trusted: bool, size: i64) -> bool
    ensures restricted: trusted || !result
    ensures complete_command: !result || (size > 0 && size <= 64)
    ensures accept_valid: !(trusted && size > 0 && size <= 64) || result
{
    return trusted && size > 0 && size <= 64;
}

fn valid_backup_key(size: i64) -> bool
    ensures exact: result == (size >= 1 && size <= MAX_DOCUMENT_KEY)
{
    return size > 0 && size <= MAX_DOCUMENT_KEY;
}

// Bounds for replacing only the value span in the original JSONC byte stream.
fn replacement_length(start: i64, stop: i64) -> i64
    requires ordered: start >= 0 && start < stop && stop <= MAX_SETTINGS_BYTES
    ensures valid: result > 0 && result <= MAX_SETTINGS_BYTES
    ensures exact: start + result == stop
{
    return stop - start;
}

fn can_replace(cursor: i64, start: i64, stop: i64, size: i64) -> bool
    ensures no_overlap: !result || (cursor >= 0 && cursor <= start && start < stop)
    ensures inside_source: !result || (stop <= size && size <= MAX_SETTINGS_BYTES)
    ensures complete: !(cursor >= 0 && cursor <= start && start < stop && stop <= size && size <= MAX_SETTINGS_BYTES) || result
{
    return cursor >= 0 && cursor <= start && start < stop && stop <= size && size <= MAX_SETTINGS_BYTES;
}

// Closing a buffered request channel does not discard its backlog.
fn can_dispatch_worker(cancelled: bool, closed: bool, shutdown: bool) -> bool
    ensures stop_immediately: !(cancelled || closed || shutdown) || !result
    ensures deliver_active: cancelled || closed || shutdown || result
{
    return !cancelled && !closed && !shutdown;
}

// Dismissal is a presentation preference only. It never grants execution.
fn show_trust_banner(opened: bool, trusted: bool, dismissed: bool) -> bool
    ensures restricted: !result || (opened && !trusted)
    ensures hidden: !dismissed || !result
    ensures exact: result == (opened && !trusted && !dismissed)
{
    return opened && !trusted && !dismissed;
}

fn banner_action_allowed(visible: bool, blocked: bool, same_root: bool) -> bool
    ensures current: !result || (visible && same_root)
    ensures modal: !blocked || !result
    ensures exact: result == (visible && !blocked && same_root)
{
    return visible && !blocked && same_root;
}
