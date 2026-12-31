import std;
import os;
import kstudio from "..";
import kstudio.src.infrastructure.exthost_bridge;
import kstudio.src.infrastructure.storage;

fn main() {
    var root: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-workspace-", root));
    defer { let _ = os::remove_dir_all(root[..]); };
    let one = str(root[..], "/one");
    let two = str(root[..], "/two");
    let ext = str(root[..], "/ext");
    assert(os::make_dir_all(one) && os::make_dir_all(two) && os::make_dir_all(ext));
    assert(setenv("KSTUDIO_WORKSPACE_FOLDERS", str(one, ";", two)));
    assert(os::write_file_atomic(str(ext, "/package.json"), "{\"name\":\"workspace\",\"publisher\":\"kstudio\",\"main\":\"./extension.js\"}"));
    assert(os::write_file_atomic(str(ext, "/extension.js"), "const v=require('vscode'); exports.activate=ctx=>ctx.subscriptions.push(v.commands.registerCommand('workspace.probe',()=>{const f=v.workspace.workspaceFolders;const hit=f[1] ? v.workspace.getWorkspaceFolder(f[1].uri) : undefined;return [String(f.length),f[0].name,f[1] ? f[1].name : 'none',hit ? hit.name : 'none'].join('|');}));"));
    assert(kense_storage::set_workspace_trusted(one[..], true));
    var host = exthost_bridge::ExtHostSession { .. };
    defer { exthost_bridge::stop_host(host); let _ = setenv("KSTUDIO_WORKSPACE_FOLDERS", ""); };
    var act = exthost_bridge::ExtHostActivateResult { .. };
    assert(exthost_bridge::activate_extension(host, one[..], ext, "kstudio.workspace", act));
    var out: u8[>..] = [];
    let exec_ok = exthost_bridge::execute_command(host, "workspace.probe", out);
    write_stdout(str("WORKSPACE_RESULT ok=", exec_ok, " out=", out[..], " err=", host.last_error[..], "\n"));
    assert(exec_ok);
    assert(out[..] == "2|one|two|two");
    print("PASS multi-root workspace folders and getWorkspaceFolder\n");
}
