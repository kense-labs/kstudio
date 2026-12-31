import std;
import kstudio from "..";
import kstudio.src.infrastructure.tasks_runner;
import kstudio.src.infrastructure.dap_client;

fn main() {
    var cwd: u8[>..] = [];
    let root = "/tmp/项目 one";
    let file = "/tmp/项目 one/src/示例.k";
    assert(tasks_runner::resolve_task_directory(root, "${workspaceFolder}/module one", cwd));
    assert(cwd[..] == "/tmp/项目 one/module one");
    assert(tasks_runner::resolve_task_directory(root, "", cwd) && cwd[..] == root);
    assert(!tasks_runner::resolve_task_directory(root, "${workspaceFolder}suffix", cwd));
    assert(!tasks_runner::resolve_task_directory(root, "${unknown}/module", cwd));
    assert(!tasks_runner::resolve_task_directory(root, "${workspaceFolder}/${missing}", cwd));
    var big: u8[>..] = [];
    big.resize(256, 'a');
    assert(tasks_runner::resolve_task_directory(big[..], "${workspaceFolder}", cwd) && cwd.len == 256);
    assert(!tasks_runner::resolve_task_directory(big[..], "${workspaceFolder}/a", cwd));
    var value: u8[..256] = "";
    assert(dap_client::resolve_launch_value("${workspaceFolder}/build/${fileBasename}", root, file, value));
    assert(value[..] == "/tmp/项目 one/build/示例.k");
    assert(dap_client::resolve_launch_value("${file}", root, file, value) && value[..] == file);
    assert(!dap_client::resolve_launch_value("--source=${file}", root, "", value) && value.len == 0);
    assert(!dap_client::resolve_launch_value("${workspaceFolder}/x", big[..], file, value) && value.len == 0);
    write_stdout("PASS workspace, file and basename expansion, UTF-8, missing context, malformed cwd and length bounds\n");
}
