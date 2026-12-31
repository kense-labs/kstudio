import std;
import kstudio from "..";
import kstudio.src.infrastructure.platform_adapter;

fn main() {
    let mac = platform_adapter::accessibility_capability_contract_for(platform_adapter::PLATFORM_MACOS, true);
    assert(mac.backend == platform_adapter::ACCESS_BACKEND_AX && mac.state == platform_adapter::ACCESS_READY);
    assert(mac.interface_ready && mac.publish_supported && mac.actions_supported);
    let win = platform_adapter::windows_uia_capability(false);
    assert(win.backend == platform_adapter::ACCESS_BACKEND_UIA && win.state == platform_adapter::ACCESS_DECLARED);
    assert(win.interface_declared && !win.interface_ready && !win.publish_supported);
    let win_probe = platform_adapter::windows_uia_capability(true);
    assert(win_probe.state == platform_adapter::ACCESS_PROBED && !win_probe.actions_supported);
    let lin = platform_adapter::linux_atspi_capability(true);
    assert(lin.backend == platform_adapter::ACCESS_BACKEND_ATSPI && lin.state == platform_adapter::ACCESS_PROBED);
    assert(lin.interface_declared && !lin.interface_ready);
    let unknown = platform_adapter::accessibility_capability_contract_for(platform_adapter::PLATFORM_UNKNOWN, false);
    assert(unknown.backend == platform_adapter::ACCESS_BACKEND_NONE && unknown.state == platform_adapter::ACCESS_UNAVAILABLE);
    write_stdout("PASS pure K accessibility capability contracts fail closed and expose platform backend state\n");
}
