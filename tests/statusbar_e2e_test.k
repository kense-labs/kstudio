import std;
import os;
import kstudio from "..";
import kstudio.src.infrastructure.exthost_bridge;
import kstudio.src.infrastructure.storage;

fn main() {
    var root: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-statusbar-", root));
    defer { let _ = os::remove_dir_all(root[..]); };
    let ext = str(root[..], "/status");
    assert(os::make_dir_all(ext));
    assert(os::write_file_atomic(str(ext, "/package.json"), "{\"name\":\"status\",\"publisher\":\"kstudio\",\"main\":\"./extension.js\"}"));
    assert(os::write_file_atomic(str(ext, "/extension.js"),
        "const v=require('vscode'); exports.activate=ctx=>ctx.subscriptions.push(v.commands.registerCommand('status.probe',()=>{const i=v.window.createStatusBarItem('status.probe',v.StatusBarAlignment.Left,10);i.text='Ready';i.tooltip='Status';i.show();return i.text;}));"));
    assert(kense_storage::set_workspace_trusted(root[..], true));
    var host = exthost_bridge::ExtHostSession { .. };
    defer { exthost_bridge::stop_host(host); };
    var act = exthost_bridge::ExtHostActivateResult { .. };
    assert(exthost_bridge::activate_extension(host, root[..], ext, "kstudio.status", act));
    var out: u8[>..] = [];
    assert(exthost_bridge::execute_command(host, "status.probe", out));
    assert(out[..] == "Ready");
    assert(host.pending_status_bar && host.status_text[..] == "Ready");
    print("PASS status bar show notification reaches pure K bridge\n");
}
