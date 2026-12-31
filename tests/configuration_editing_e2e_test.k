import std;
import os;
import kstudio from "..";
import kstudio.src.infrastructure.exthost_bridge;
import kstudio.src.infrastructure.storage;

fn main() {
    var root: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-config-ext-", root));
    defer { let _ = os::remove_dir_all(root[..]); };
    let ext = str(root[..], "/ext");
    assert(os::make_dir_all(ext));
    assert(os::write_file_atomic(str(ext, "/package.json"), "{\"name\":\"config\",\"publisher\":\"kstudio\",\"main\":\"./extension.js\",\"contributes\":{\"configuration\":{\"title\":\"Config\",\"properties\":{\"worker.name\":{\"type\":\"string\",\"default\":\"baseline\"}}}}}"));
    assert(os::write_file_atomic(str(ext, "/extension.js"), "const v=require('vscode'); exports.activate=ctx=>ctx.subscriptions.push(v.commands.registerCommand('config.probe',async()=>{const c=v.workspace.getConfiguration('worker');const before=c.get('name','missing');if(before==='after-dispose'){let rejected=false;try{await c.update('name',42);}catch{rejected=true;}await c.update('name','local',v.ConfigurationTarget.Workspace);const i=c.inspect('name');await c.update('name',undefined,v.ConfigurationTarget.Workspace);return [rejected,i.globalValue,i.workspaceValue,c.get('name')].join('|');}const has=c.has('name');const inspected=c.inspect('name');let events=0;const d=v.workspace.onDidChangeConfiguration(e=>{if(e.affectsConfiguration('worker.name'))events++;});await c.update('name','changed');const after=c.get('name');d.dispose();await c.update('name','after-dispose');return [before,String(has),String(inspected.defaultValue),after,String(events),String(c.get('name'))].join('|');}));"));
    assert(kense_storage::set_workspace_trusted(root[..], true));
    var host = exthost_bridge::ExtHostSession { .. };
    defer { exthost_bridge::stop_host(host); };
    var activated = exthost_bridge::ExtHostActivateResult { .. };
    assert(exthost_bridge::activate_extension(host, root[..], ext, "kstudio.configuration", activated));
    var out: u8[>..] = [];
    assert(exthost_bridge::execute_command(host, "config.probe", out));
    assert(out[..] == "baseline|true|baseline|changed|1|after-dispose");
    var saw_event = false;
    for _ in 80 {
        if host.pending_configuration.len > 0 {
            let ev = host.pending_configuration[0];
            assert(ev.section[..] == "worker" && ev.key[..] == "name" && ev.value[..] == "changed");
            saw_event = true;
            break;
        }
        let _ = exthost_bridge::poll_notifications(host);
    }
    assert(saw_event);
    exthost_bridge::stop_host(host);
    var fresh = exthost_bridge::ExtHostSession { .. };
    defer { exthost_bridge::stop_host(fresh); };
    assert(exthost_bridge::activate_extension(fresh, root[..], ext, "kstudio.configuration", activated));
    out.clear();
    assert(exthost_bridge::execute_command(fresh, "config.probe", out));
    assert(out[..] == "true|after-dispose|local|after-dispose");
    print("PASS extension schema, persistence, workspace precedence and revert\n");
    print("PASS extension configuration defaults inspect update event and disposal semantics\n");
}
