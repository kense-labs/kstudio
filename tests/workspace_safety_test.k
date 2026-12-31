// Requires two fresh, isolated directories for trust state and installed extensions.
import std;
import os;
import kstudio from "..";
import kstudio.src.infrastructure.storage;
import kstudio.src.infrastructure.ext_registry;
import kstudio.src.infrastructure.exthost_bridge;
import kstudio.src.infrastructure.lsp_client;
import kstudio.src.domain.workspace_policy;

fn test_settings(ws: const u8[:]) {
    let dirs = ["/.vscode", "/.vsrustium", "/.rscode", "/.kstudio"];
    for d in dirs { assert(os::make_dir_all(str(ws, d))); }
    let old = str(ws, "/.vscode/settings.json");
    let first = "{\"editor.fontSize\":11,\"editor.tabSize\":2,\"breadcrumbs.enabled\":false}";
    assert(os::write_file_atomic(old, first));
    assert(os::write_file_atomic(str(ws, "/.vsrustium/settings.json"), "{\"editor.fontSize\":13,\"editor.tabSize\":8}"));
    assert(os::write_file_atomic(str(ws, "/.rscode/settings.json"), "{\"editor.fontSize\":15,\"editor.lineNumbers\":\"relative\"}"));
    var p = kense_storage::DesktopPrefs { .. };
    assert(kense_storage::load_workspace_settings(ws, p));
    assert(p.editor_font_size == 15 && p.editor_tab_size == 8 && !p.breadcrumbs_enabled && p.editor_line_numbers == 2);
    let path = str(ws, "/.kstudio/settings.json");
    let unknown = "\"extension.options\": [1e+030,{\"editor.fontSize\": 72,\"url\":\"https://example.invalid/a/*b*/\"},]";
    let src = str("{ // keep\r\n\"editor.fontSize\":17,/* preserve */\"editor.wordWrap\":\"bounded\",\"terminal_shell\":\"/bin/bash\",", unknown, ",\n}\n");
    assert(os::write_file_atomic(path, src));
    assert(kense_storage::load_workspace_settings(ws, p));
    assert(p.editor_font_size == 17 && p.editor_word_wrap && p.terminal_shell[..] == "/bin/zsh");
    p.editor_font_size = 18;
    p.editor_tab_size = 4;
    assert(kense_storage::save_workspace_settings(ws, p));
    var out: u8[>..] = [];
    assert(os::read_file(path, out));
    assert(find(out[..], unknown) >= 0);
    assert(find(out[..], "// keep\r\n") >= 0 && find(out[..], "/* preserve */") >= 0);
    assert(find(out[..], "\"editor.fontSize\":18") >= 0 && find(out[..], "\"bounded\"") >= 0);
    assert(find(out[..], "\"terminal_shell\":\"/bin/bash\"") >= 0);
    assert(kense_storage::set_workspace_trusted(ws, true));
    assert(kense_storage::load_workspace_settings(ws, p));
    assert(p.editor_font_size == 18 && p.editor_tab_size == 4 && p.terminal_shell[..] == "/bin/bash");
    assert(kense_storage::set_workspace_trusted(ws, false));
    out.clear();
    assert(os::read_file(old, out) && out[..] == first);
    let bad = ["{\"broken\":", "[]", "{/*", "{,}", "{\"editor.fontSize\":{}}"];
    for broken in bad {
        assert(os::write_file_atomic(path, broken));
        assert(!kense_storage::save_workspace_settings(ws, p));
        out.clear();
        assert(os::read_file(path, out) && out[..] == broken);
    }
    assert(os::delete_file(path));
    assert(symlink(old, path));
    assert(!kense_storage::save_workspace_settings(ws, p));
    out.clear();
    assert(os::read_file(old, out) && out[..] == first);
    assert(os::delete_file(path));
    assert(kense_storage::save_workspace_settings(ws, p));
    assert(kense_storage::load_workspace_settings(ws, p));
    write_stdout("PASS SAFE-08 legacy settings, JSONC preservation, shell trust, malformed and symlink rejection\n");
}

fn test_backups(ws: const u8[:]) {
    assert(!kense_storage::save_hot_backup(ws, "", "discard"));
    var large: u8[>..] = [];
    large.resize(8388609, 'x');
    large[large.len - 1] = 'y';
    for i in 38 {
        assert(kense_storage::save_hot_backup(ws, str("untitled:", i), str("dirty ", i)));
    }
    let digest = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";
    assert(kense_storage::save_hot_backup(ws, "untitled:large", large[..], digest));
    assert(kense_storage::save_hot_backup(ws, "untitled:empty", ""));
    var paths: u8[..512][>..] = [];
    var arena: u8[>..] = [];
    var offsets: i64[>..] = [];
    var sizes: i64[>..] = [];
    var digests: u8[..64][>..] = [];
    assert(kense_storage::list_hot_backups_with_digest(ws, paths, arena, offsets, sizes, digests) == 40);
    var found = false;
    for i in paths.len {
        if paths[i][..] == "untitled:large" {
            assert(arena[offsets[i]..(offsets[i] + sizes[i])] == large[..]);
            assert(digests[i][..] == digest);
            found = true;
        } else { assert(digests[i].len == 0); }
    }
    assert(found);
    write_stdout("PASS hot-exit restored 40 buffers including empty and >8 MiB text\n");
}

fn test_policy_contracts() {
    assert(workspace_policy::resolve_file_icons(true, false, false));
    assert(!workspace_policy::resolve_file_icons(true, true, true));
    assert(workspace_policy::allow_extension_code(true, true, true));
    assert(!workspace_policy::allow_extension_code(false, true, true));
    assert(!workspace_policy::allow_extension_code(true, false, true));
    assert(workspace_policy::allow_workspace_shell(true, 16));
    assert(!workspace_policy::allow_workspace_shell(false, 16));
    assert(!workspace_policy::allow_workspace_shell(true, 65));
    assert(workspace_policy::valid_backup_key(1));
    assert(!workspace_policy::valid_backup_key(513));
    assert(workspace_policy::can_dispatch_worker(false, false, false));
    assert(!workspace_policy::can_dispatch_worker(true, false, false));
    write_stdout("PASS workspace policy gates extension code, shell, icons, backups and worker dispatch\n");
}

fn test_workspace_trust(ws: const u8[:]) {
    let ext = str(ws, "/.kstudio/extensions/trust-check");
    assert(os::make_dir_all(ext));
    assert(os::write_file_atomic(str(ext, "/package.json"),
        "{\"name\":\"trust-check\",\"publisher\":\"test\",\"main\":\"activate.js\",\"contributes\":{\"lspServers\":[{\"language\":\"test\",\"command\":\"/bin/echo\"}]}}"));
    assert(os::write_file_atomic(str(ext, "/activate.js"),
        "const api=require('vscode'); exports.activate=()=>api.commands.registerCommand('trust.state',()=>String(api.workspace.isTrusted));"));
    var exts: ext_registry::ExtManifest[>..] = [];
    ext_registry::discover_all(ws, exts, true);
    for i in exts.len { assert(exts[i].id[..] != "test.trust-check"); }
    assert(lsp_client::g_custom_servers.len == 0);
    var host = exthost_bridge::ExtHostSession { .. };
    defer { exthost_bridge::stop_host(host); };
    var result = exthost_bridge::ExtHostActivateResult { .. };
    assert(!exthost_bridge::activate_workspace_extension(host, ws, ext, "test.trust-check", result));
    assert(!host.running);
    assert(kense_storage::set_workspace_trusted(ws, true));
    assert(kense_storage::is_workspace_trusted(str(ws, "/.")));
    assert(!kense_storage::is_workspace_trusted(ext));
    ext_registry::discover_all(ws, exts, true);
    assert(lsp_client::g_custom_servers.len == 1);
    assert(exthost_bridge::activate_workspace_extension(host, ws, ext, "test.trust-check", result));
    var msg: u8[>..] = [];
    assert(exthost_bridge::execute_command(host, "trust.state", msg));
    assert(msg[..] == "true");
    assert(kense_storage::set_workspace_trusted(ws, false));
    assert(!kense_storage::is_workspace_trusted(ws));
    assert(!exthost_bridge::activate_workspace_extension(host, ws, ext, "test.trust-check", result));
    assert(!host.running);
    ext_registry::discover_all(ws, exts, true);
    assert(lsp_client::g_custom_servers.len == 0);
    write_stdout("PASS exact workspace trust, restricted discovery, live JS host, revoke and stop\n");
}

fn main() {
    var state: u8[>..] = [];
    var ext: u8[>..] = [];
    assert(env("KSTUDIO_DATA_DIR", state) && state.len > 0);
    assert(env("KSTUDIO_HOME_OVERRIDE", ext) && ext.len > 0);
    var ws: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-safe08-", ws));
    defer { let _ = os::remove_dir_all(ws[..]); };
    assert(!kense_storage::is_workspace_trusted(ws[..]));
    test_settings(ws[..]);
    test_workspace_trust(ws[..]);
    test_backups(ws[..]);
    test_policy_contracts();
}
