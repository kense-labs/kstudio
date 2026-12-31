// Exercise the actual launch directory without writing to a user's profile.
import std;
import os;
import kstudio from "..";
import kstudio.src.infrastructure.storage;
import kstudio.src.infrastructure.open_vsx;
import kstudio.src.infrastructure.exthost_bridge;

fn probe_extension(ws: const u8[:], expected: const u8[:]) {
    assert(kense_storage::set_workspace_trusted(ws, true));
    var host = exthost_bridge::ExtHostSession { .. };
    defer { exthost_bridge::stop_host(host); };
    var result = exthost_bridge::ExtHostActivateResult { .. };
    // This first extension deliberately changes the host cwd.
    assert(exthost_bridge::activate_workspace_extension(host, ws, "./kstudio/extensions/switch", "test.switch", result));
    assert(exthost_bridge::activate_workspace_extension(host, ws, "./kstudio/extensions/probe", "test.profile", result));
    var message: u8[>..] = [];
    assert(exthost_bridge::execute_command(host, "profile.increment", message));
    assert(message[..] == expected);
}

fn main() {
    var launch: u8[>..] = [];
    var script: u8[>..] = [];
    var previous: u8[>..] = [];
    assert(realpath(".", previous));
    assert(realpath("assets/exthost/kstudio_exthost.mjs", script));
    assert(setenv("KSTUDIO_EXTHOST_SCRIPT", script[..]));
    assert(os::create_temp_dir("kstudio-profile-", launch));
    defer { assert(chdir(previous[..])); let _ = os::remove_dir_all(launch[..]); };
    assert(chdir(launch[..]));
    assert(setenv("KSTUDIO_HOME_OVERRIDE", ""));
    assert(setenv("KSTUDIO_DATA_DIR", ""));
    var state: u8[>..] = [];
    var ext: u8[>..] = [];
    assert(kense_storage::data_dir(state) && state[..] == "./kstudio");
    open_vsx::kstudio_home_dir(ext);
    assert(ext[..] == state[..]);
    open_vsx::extensions_root_dir(ext);
    assert(ext[..] == "./kstudio/extensions");
    write_stdout("PASS preferences and extensions use ./kstudio\n");

    let first = str(launch[..], "/one");
    let second = str(launch[..], "/two");
    assert(os::make_dir_all(first) && os::make_dir_all(second));
    let switch_dir = str(ext[..], "/switch");
    assert(os::make_dir_all(switch_dir));
    assert(os::write_file_atomic(str(switch_dir, "/package.json"),
        "{\"publisher\":\"test\",\"name\":\"switch\",\"main\":\"index.js\"}"));
    assert(os::write_file_atomic(str(switch_dir, "/index.js"),
        "exports.activate=()=>process.chdir(__dirname);"));
    let probe = str(ext[..], "/probe");
    assert(os::make_dir_all(probe));
    assert(os::write_file_atomic(str(probe, "/package.json"),
        "{\"publisher\":\"test\",\"name\":\"profile\",\"main\":\"index.js\"}"));
    assert(os::write_file_atomic(str(probe, "/index.js"),
        str("exports.activate=ctx=>require('vscode').commands.registerCommand('profile.increment',async()=>{",
            "require('fs').writeFileSync(require('path').join(ctx.globalStoragePath,'state.json'),'[]');",
            "const g=ctx.globalState,w=ctx.workspaceState;await g.update('n',g.get('n',0)+1);await w.update('n',w.get('n',0)+1);return g.get('n')+'/'+w.get('n');});")));
    probe_extension(first, "1/1");
    probe_extension(second, "2/1");
    probe_extension(first, "3/2");
    assert(os::file_exists("./kstudio/extensionStorage/test.profile/global/state.json"));
    var own: u8[>..] = [];
    assert(os::read_file("./kstudio/extensionStorage/test.profile/global/files/state.json", own) && own[..] == "[]");
    assert(!os::is_dir(str(first, "/kstudio")) && !os::is_dir(str(second, "/kstudio")));
    write_stdout("PASS relative extension launch, persistent global and per-workspace state across three JS hosts\n");
}
