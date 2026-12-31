import std;
import kstudio from "..";
import kstudio.src.domain.kense_os_window;

fn main() {
    assert(kense_os_window::classify_native_window_host(false, false, false) == kense_os_window::NATIVE_WINDOW_RUNTIME_MISSING);
    assert(kense_os_window::classify_native_window_host(true, false, false) == kense_os_window::NATIVE_WINDOW_GRAPHICS_MISSING);
    assert(kense_os_window::classify_native_window_host(true, true, false) == kense_os_window::NATIVE_WINDOW_APP_PROTOCOL_MISSING);
    assert(kense_os_window::native_window_host_ready(true, true, true));
    assert(!kense_os_window::native_window_host_ready(true, true, false));
    assert(kense_os_window::valid_geometry(0, 0, 1280, 800));
    assert(!kense_os_window::valid_geometry(0, 0, 640, 480));
    var s = kense_os_window::open("window-1", "/workspace/demo", 12, 24, 1440, 900);
    assert(kense_os_window::is_open_state(s.state));
    assert(kense_os_window::same_geometry_values(s.x, s.y, s.width, s.height, 12, 24, 1440, 900));
    let hidden = kense_os_window::hide(s);
    assert(kense_os_window::is_hidden_state(hidden.state));
    let restored = kense_os_window::restore(hidden);
    assert(kense_os_window::is_open_state(restored.state) && restored.workspace[..] == "/workspace/demo");
    let closed = kense_os_window::close(restored);
    assert(kense_os_window::is_closed_state(closed.state) && closed.instance_id[..] == "window-1");
    print("PASS Kense OS window lifecycle snapshot contract\n");
}
