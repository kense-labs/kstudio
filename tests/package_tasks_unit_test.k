import std;
import os;
import kstudio from "..";
import kstudio.src.infrastructure.tasks_runner;

fn main() {
    var root: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-package-tasks-", root));
    defer { let _ = os::remove_dir_all(root[..]); };
    let package_path = str(root[..], "/package.json");
    let package = "{\"scripts\":{\"build\":\"k check --locked\",\"test\":\"k test\"}}";
    assert(os::write_file_atomic(package_path, package));
    assert(os::write_file_atomic(str(root[..], "/Gruntfile.js"), "module.exports = {};"));
    assert(os::write_file_atomic(str(root[..], "/gulpfile.js"), "exports.default = () => {};"));
    assert(os::write_file_atomic(str(root[..], "/Jakefile"), "task('default', function() {});"));
    var tasks: tasks_runner::WorkspaceTask[>..] = [];
    tasks_runner::discover_tasks(root[..], tasks);
    var npm_build = false;
    var npm_test = false;
    var grunt = false;
    var gulp = false;
    var jake = false;
    for i in tasks.len {
        if tasks[i].label[..] == "npm:build" && tasks[i].command[..] == "npm run 'build'" { npm_build = true; }
        if tasks[i].label[..] == "npm:test" { npm_test = true; }
        if tasks[i].label[..] == "grunt" && tasks[i].source[..] == "grunt" { grunt = true; }
        if tasks[i].label[..] == "gulp" && tasks[i].source[..] == "gulp" { gulp = true; }
        if tasks[i].label[..] == "jake" && tasks[i].source[..] == "jake" { jake = true; }
    }
    assert(npm_build && npm_test && grunt && gulp && jake);
    print("PASS npm package scripts plus Grunt Gulp and Jake task discovery\n");
}
